#!/usr/bin/env bash
# tests/integration/engine-isolation-test.sh
# Acceptance tests for ADR-023 engine isolation (#1629).
#
# The engine must be stable for the whole run: a pipeline executing from the
# working tree it is editing changes the machinery evaluating its own next stage.
# #1305 is the case study — its build stage moved the same accessors four times
# across 5 iterations and never converged.
#
# SPEC-1: `pipeline start` from INSIDE the target repo is refused (rc=2)
# SPEC-2: the refusal names both roots and the remedy (actionable, not cryptic)
# SPEC-3: --dev-engine permits it, and warns that mid-run edits will land
# SPEC-4: ZBUILD_DEV_ENGINE=1 is an equivalent escape hatch
# SPEC-5: an engine install.sh installed, outside the target repo, is permitted
# SPEC-6: other subcommands are unaffected — the guards are scoped to pipeline start and resume
# SPEC-7: a symlinked path to the engine must not silently disable the guard (#1641)
# SPEC-8: --dev-engine still works in that spelling (the hole is closed, not the door)
# SPEC-9: every CLI launch reports its own wall/user/sys time on stdout (#2167) — inside
#   the pipeline's test stage this file hit the 480 s bound twice with ~7x the CPU of
#   ordinary CI, and the file total could not say whether one launch or all seven was slow
# ADR-023 §1: a pipeline runs only from an engine install.sh installed (#1762).
# SPEC-10: a checkout started outside the target is refused, saying how to install
# SPEC-11: --dev-engine runs the checkout on purpose, warning what that risks
# SPEC-12: it is the engine that runs that counts, not where ZBUILD_HOME points,
#   in the guard and in the run's record of which engine ran
# SPEC-13: resuming a pipeline is held to the same rules, the isolation one included
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "ADR-023 engine isolation (#1629)"
setup_test_env "engine-isolation"
# The guards under test: the deliberate override setup_test_env sets is off.
unset ZBUILD_DEV_ENGINE

# #1921 follow-up: reserved test identity (zb_test_issue). These were real
# issue numbers; a run keyed to one writes fabricated prior work onto that
# issue's state branch. Only identity positions and the strings DERIVED from
# them are swept — a bare number elsewhere is not an identity.
_ZB_ID="$(zb_test_issue)"

# A throwaway git repo standing in for the target being worked on.
TARGET="$TEST_TEMP_DIR/target"
mkdir -p "$TARGET"
git -C "$TARGET" init -q 2>/dev/null
git -C "$TARGET" config user.email t@t; git -C "$TARGET" config user.name t
: > "$TARGET/file.txt"; git -C "$TARGET" add -A; git -C "$TARGET" commit -qm init 2>/dev/null

# An engine install.sh installed, outside the target (#1762): made by install.sh
# itself, so the test holds whatever install.sh really leaves behind.
INSTALLED="$TEST_TEMP_DIR/zhome"
_inst_rc=0
ZBUILD_HOME="$INSTALLED" ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/bin" \
    bash "$REPO_ROOT/install.sh" > "$TEST_TEMP_DIR/install.log" 2>&1 || _inst_rc=$?
assert_eq "[SPEC-10] setup: install.sh installed the engine ($(tail -n 3 "$TEST_TEMP_DIR/install.log"))" "0" "$_inst_rc"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"

# _run_in <dir> [extra args...] — invoke the repo's CLI from <dir>, capture rc+output.
# --dry-run keeps this cheap: the guard fires before any stage dispatch.
# _launch <label> <dir> <cli> [args...] — one CLI launch, timed. Prints
# `launch <label> real=<s> user=<s> sys=<s>` so a slow run says WHICH launch
# was slow and whether it was more work (user+sys up) or a slower box (real
# up, CPU flat). Sets _OUT/_RC.
_LAUNCHES=0; _LAUNCH_LINES=""
# bash's `time` prints the fraction digit by digit, and when the milliseconds
# round up to 1000 the carry comes out as '0'+10 — `13.:00` for 14.000 (seen
# once in six suites, #1850). Undo exactly that carry; anything else stays as
# printed, so SPEC-9 still fails on a value that is not a number.
_time_carry() {
    local v="$1"
    if [[ "$v" =~ ^([0-9]+)\.:([0-9]*)$ ]]; then
        # same number of fraction digits as printed, all zero
        printf '%d.%0*d' "$(( BASH_REMATCH[1] + 1 ))" "$(( ${#BASH_REMATCH[2]} + 1 ))" 0
    else
        printf '%s' "$v"
    fi
}
_launch() {
    local label="$1" dir="$2" cli="$3"; shift 3
    local tf; tf="$(mktemp "$TEST_TEMP_DIR/launch.XXXXXX")"
    # `time` on a { } group runs in THIS shell, so _OUT/_RC survive; its one
    # report line is the group's stderr (the launch's own stderr is in _OUT).
    { TIMEFORMAT='%R %U %S'; time { _OUT="$(cd "$dir" && bash "$cli" pipeline start --issue "$_ZB_ID" --dry-run "$@" 2>&1)"; _RC=$?; }; } 2> "$tf"
    _LAUNCHES=$((_LAUNCHES + 1))
    local r u y; read -r r u y < "$tf"; rm -f "$tf"
    r="$(_time_carry "${r:-}")"; u="$(_time_carry "${u:-}")"; y="$(_time_carry "${y:-}")"
    local line; line="$(printf 'launch %s real=%s user=%s sys=%s' "$label" "${r:-?}" "${u:-?}" "${y:-?}")"
    printf '%s\n' "$line"; _LAUNCH_LINES+="$line"$'\n'
}
# _run_in <label> <dir> [extra args...] — the repo's own CLI from <dir>.
_run_in() {
    local label="$1" dir="$2"; shift 2
    _launch "$label" "$dir" "$REPO_ROOT/scripts/zbuild" "$@"
}

# ── SPEC-1/2: refused from inside the engine's own repo, with an actionable message ──
# The engine here is $REPO_ROOT/scripts/zbuild, so running from $REPO_ROOT makes
# engine root == target root — exactly the CI shape this issue fixes.
_run_in inside-repo "$REPO_ROOT"
assert_eq "[SPEC-1] pipeline start from inside the target repo is refused (rc=2)" "2" "$_RC"
_msg_ok=0
grep -q "engine isolation" <<< "$_OUT" && \
grep -q "engine root:" <<< "$_OUT" && \
grep -q "target root:" <<< "$_OUT" && \
grep -q "install.sh" <<< "$_OUT" && \
grep -q -- "--dev-engine" <<< "$_OUT" && _msg_ok=1
if [[ "$_msg_ok" -eq 1 ]]; then
    assert_pass "[SPEC-2] refusal names both roots, the install remedy, and the override"
else
    assert_fail "[SPEC-2] refusal must be actionable" "output: $_OUT"
fi

# ── SPEC-3: --dev-engine permits it, and says what the risk is ──────────────
_run_in dev-engine "$REPO_ROOT" --dev-engine
if [[ "$_RC" -ne 2 ]] && grep -q "dev-engine" <<< "$_OUT"; then
    assert_pass "[SPEC-3] --dev-engine permits the run and warns about mid-run edits"
else
    assert_fail "[SPEC-3] --dev-engine must permit the run with a warning" "rc=$_RC output: $_OUT"
fi

# ── SPEC-4: env-var escape hatch is equivalent ──────────────────────────────
ZBUILD_DEV_ENGINE=1 _launch env-override "$REPO_ROOT" "$REPO_ROOT/scripts/zbuild"
if [[ "$_RC" -ne 2 ]] && grep -q "dev-engine" <<< "$_OUT"; then
    assert_pass "[SPEC-4] ZBUILD_DEV_ENGINE=1 is an equivalent escape hatch"
else
    assert_fail "[SPEC-4] ZBUILD_DEV_ENGINE=1 must permit the run" "rc=$_RC output: $_OUT"
fi

# ── SPEC-5: an installed engine outside the target repo is permitted ────────
# This is the installed shape: engine at $ZBUILD_HOME, target elsewhere. No
# guard may fire, so the run proceeds past them (whatever it does next).
ZBUILD_HOME="$TEST_TEMP_DIR/elsewhere" _launch installed-outside "$TARGET" "$INSTALLED/scripts/zbuild"
_installed_out="$_OUT"
if [[ "$_RC" -ne 2 ]] && ! grep -q "refusing" <<< "$_OUT"; then
    assert_pass "[SPEC-5] an engine install.sh installed, outside the target repo, is permitted"
else
    assert_fail "[SPEC-5] no guard may fire for an installed engine outside the target" \
        "rc=$_RC output: $_OUT"
fi

# ── SPEC-12: the run records the engine that ran ────────────────────────
_inst_sha=""
while IFS= read -r _l; do [[ "$_l" == sha=* ]] && _inst_sha="${_l#sha=}"; done < "$INSTALLED/version"
assert_gt "[SPEC-12] setup: install.sh recorded a sha" "${#_inst_sha}" 0
assert_contains "[SPEC-12] an installed engine run with ZBUILD_HOME elsewhere records its own version" \
    "$_installed_out" "engine: sha=$_inst_sha"

# ── SPEC-10: a checkout outside the target is refused ─────────────────
_run_in checkout-outside "$TARGET"
assert_eq "[SPEC-10] pipeline start from a checkout install.sh did not install is refused (rc=2)" "2" "$_RC"
assert_contains "[SPEC-10] the refusal says how to install" "$_OUT" "./install.sh"
assert_contains "[SPEC-10] the refusal names the deliberate override" "$_OUT" "--dev-engine"

# ── SPEC-11: --dev-engine runs the checkout on purpose, with a warning ─
ZBUILD_HOME="$INSTALLED" _run_in checkout-dev "$TARGET" --dev-engine
assert_contains "[SPEC-11] the warning says what running a checkout risks" "$_OUT" "WILL affect later stages"
_sha_line=""
grep -q "engine: sha=" <<< "$_OUT" && _sha_line="an install's version"
assert_eq "[SPEC-12] a checkout run with ZBUILD_HOME at an install does not record that install's version" "" "$_sha_line"
if [[ "$_RC" -ne 2 ]] && ! grep -q "refusing" <<< "$_OUT" && grep -q "dev-engine:" <<< "$_OUT"; then
    assert_pass "[SPEC-11] --dev-engine runs a checkout outside the target, with a warning"
else
    assert_fail "[SPEC-11] --dev-engine must permit the checkout with a warning" "rc=$_RC output: ${_OUT:0:400}"
fi

# ── SPEC-12: the engine that runs counts, not ZBUILD_HOME ─────────────
ZBUILD_HOME="$INSTALLED" _run_in checkout-zhome "$TARGET"
assert_eq "[SPEC-12] a checkout is refused even with ZBUILD_HOME at a real install (rc=2)" "2" "$_RC"

# ── SPEC-13: resume is held to the same rule ──────────────────────────
# The state directory is empty, so a resume that gets past the guard stops at
# "nothing to resume" (rc 1); a refused one never looks.
_resume() { _OUT="$(cd "$TARGET" && bash "$1" pipeline resume "${@:2}" 2>&1)"; _RC=$?; }
_resume "$REPO_ROOT/scripts/zbuild"
assert_eq "[SPEC-13] pipeline resume from a checkout is refused (rc=2)" "2" "$_RC"
_resume "$REPO_ROOT/scripts/zbuild" --dev-engine
assert_contains "[SPEC-13] resume --dev-engine gets past the guard to the state lookup" "$_OUT" "nothing to resume"
_resume "$INSTALLED/scripts/zbuild"
assert_contains "[SPEC-13] resume from the installed engine gets past the guard to the state lookup" "$_OUT" "nothing to resume"
# An installed engine inside the target repo: install.sh's own output, copied in
_rc=0
cp -R "$INSTALLED" "$TARGET/.zb" || _rc=$?
assert_eq "[SPEC-13] setup: the installed engine was copied into the target" "0" "$_rc"
_resume "$TARGET/.zb/scripts/zbuild"
assert_eq "[SPEC-13] resume from an installed engine inside the target repo is refused (rc=2)" "2" "$_RC"
assert_contains "[SPEC-13] the refusal is the isolation one" "$_OUT" "engine isolation"

# ── SPEC-6: the guard is scoped to `pipeline start` only ────────────────────
# `--version` must keep working from inside the repo, or every dev invocation
# and half the test suite would break.
_ver_out="$(cd "$REPO_ROOT" && bash "$REPO_ROOT/scripts/zbuild" --version 2>&1)"; _ver_rc=$?
if [[ "$_ver_rc" -eq 0 ]] && ! grep -q "engine isolation" <<< "$_ver_out"; then
    assert_pass "[SPEC-6] non-pipeline subcommands are unaffected by the guard"
else
    assert_fail "[SPEC-6] the guard must be scoped to pipeline start" \
        "rc=$_ver_rc output: $_ver_out"
fi

# ── SPEC-7: a symlinked path must not defeat the guard ─────────────────────
# The engine root came from `pwd` (LOGICAL — symlinks intact) and the target root
# from `git rev-parse --show-toplevel` (PHYSICAL). For the SAME directory reached
# through a symlink the two spellings differ, the string compare failed, and the
# guard silently did not fire (#1641).
#
# This is what made the file above fail inside the pipeline's own test staging
# copy: `plugins/tool/test/plugin.sh` stages into $TMPDIR, and on macOS that is
# under /var -> /private/var. So SPEC-1..4 passed from the repo and failed for
# every dogfood run. Symlinking the repo reproduces it without copying the tree.
LINK="$TEST_TEMP_DIR/engine-via-symlink"
ln -s "$REPO_ROOT" "$LINK"
_launch symlink "$LINK" "$LINK/scripts/zbuild"; _sl_out="$_OUT"; _sl_rc=$_RC
if [[ "$_sl_rc" -eq 2 ]] && grep -q "engine isolation" <<< "$_sl_out"; then
    assert_pass "[SPEC-7] the guard still refuses when the engine is reached via a symlink"
else
    assert_fail "[SPEC-7] a symlinked path must not silently disable engine isolation" \
        "rc=$_sl_rc link=$LINK -> $(cd "$LINK" && pwd -P) output: ${_sl_out:0:400}"
fi

# ── SPEC-8: the escape hatch still works through a symlink ─────────────────
# Canonicalising must not make --dev-engine unreachable in the spelling where the
# guard newly fires — otherwise SPEC-7 would trade a silent hole for a hard block.
_launch symlink-dev "$LINK" "$LINK/scripts/zbuild" --dev-engine; _sl_dev_out="$_OUT"; _sl_dev_rc=$_RC
if [[ "$_sl_dev_rc" -ne 2 ]] && grep -q "dev-engine" <<< "$_sl_dev_out"; then
    assert_pass "[SPEC-8] --dev-engine still permits the run via a symlinked path"
else
    assert_fail "[SPEC-8] the override must work in the spelling where the guard fires" \
        "rc=$_sl_dev_rc output: ${_sl_dev_out:0:400}"
fi

# ── SPEC-9 (#2167): every launch reported its own time ─────────────────────
# The lines above are the diagnostic; this pins that they were printed, one
# per launch, with numeric real/user/sys — so a future edit cannot silently
# drop them or leave a "?" where a number should be.
_timed="$(grep -cE '^launch [a-z-]+ real=[0-9]+\.[0-9]+ user=[0-9]+\.[0-9]+ sys=[0-9]+\.[0-9]+$' <<< "$_LAUNCH_LINES" || true)"
assert_eq "[SPEC-9] every pipeline-start launch printed a numeric timing line (one per launch)" "$_LAUNCHES" "$_timed"
assert_eq "[SPEC-9] every launch above ran" "9" "$_LAUNCHES"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
