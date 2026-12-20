#!/usr/bin/env bash
# Tests: #1919 (C10) — permissions.sh builds the spawn settings file.
# #2180: the mode is bypassPermissions (never-ask); see P7-P9 in permissions.sh.
# SPEC-2: the spawn grants the repo root + stage scratch + run artifact dir, via
#         --add-dir. The artifact dir joined in #1961: this file's original claim
#         was "exactly the repo root + stage scratch", which described the code
#         rather than the requirement and so stayed green while every design
#         stage died on a refused write. The REQUIREMENT — the grant covers every
#         path the engine hands a model as a literal write target — is asserted,
#         manifest-derived, in tests/unit/router-permissions-grant-coverage-test.sh.
# SPEC-3: missing jq causes spawn refusal (rc≠0), not silent bypass.
# SPEC-4: grep core/router/ for skip-permissions returns nothing.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "router-permissions — spawn settings + never-ask posture (#1919, #2180)"
setup_test_env "router-permissions"
_test_cleanup_hook() { cleanup_test_env; }

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENTS_DIR="$TEST_TEMP_DIR/events"
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events/events.jsonl"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
mkdir -p "$TEST_TEMP_DIR/events"

# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
# shellcheck source=../../core/router/permissions.sh
source "$REPO_ROOT/core/router/permissions.sh"

# ─── P1: SPEC-2 — the spawn grants repo root + scratch via --add-dir ─────────
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch-p1"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo-p1"
export ZBUILD_ARTIFACT_DIR="$TEST_TEMP_DIR/run-p1/artifacts"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_REPO_ROOT" "$ZBUILD_ARTIFACT_DIR"

_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
set +e
_zbuild_build_permissions_settings
rc_p1=$?
set -e

assert_eq "[SPEC-2] P1: _zbuild_build_permissions_settings returns rc=0" "0" "$rc_p1"
if [[ -n "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" ]]; then
    assert_pass "[SPEC-2] P1: settings file path is non-empty"
else
    assert_fail "[SPEC-2] P1: settings file path is non-empty" "path is empty"
fi

if [[ -f "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" ]]; then
    assert_pass "[SPEC-2] P1: settings file exists on disk"
else
    assert_fail "[SPEC-2] P1: settings file exists on disk" "file missing: $_ZBUILD_PERMISSIONS_SETTINGS_FILE"
fi

# The GRANT is argv, not the settings file. #1919 P2b measured on CLI 2.1.241:
# a dir listed in `permissions.allowedDirectories` is NOT writable — the identical
# write is refused under that key and succeeds under --add-dir (P4). Asserting the
# JSON key would therefore have passed while the stage's scratch dir stayed
# unwritable, which is exactly the state this branch shipped in before the probes
# were run. Assert the flags the spawn actually carries.
_args="$(_zbuild_permission_args)"
if grep -qxF "$ZBUILD_REPO_ROOT" <<< "$(grep -A1 -xF -- '--add-dir' <<< "$_args" | grep -vxF -- '--add-dir')"; then
    assert_pass "[SPEC-2] P1: spawn grants ZBUILD_REPO_ROOT via --add-dir"
else
    assert_fail "[SPEC-2] P1: spawn grants ZBUILD_REPO_ROOT via --add-dir" "args: $_args"
fi
if grep -qxF "$ZBUILD_STAGE_SCRATCH" <<< "$(grep -A1 -xF -- '--add-dir' <<< "$_args" | grep -vxF -- '--add-dir')"; then
    assert_pass "[SPEC-2] P1: spawn grants ZBUILD_STAGE_SCRATCH via --add-dir"
else
    assert_fail "[SPEC-2] P1: spawn grants ZBUILD_STAGE_SCRATCH via --add-dir" "args: $_args"
fi
# PW1 (ADR-058 §3): those three and nothing else, the run's state folder above all.
ZBUILD_STATE_DIR="$TEST_TEMP_DIR/run-p1/state" _zbuild_build_permissions_settings
_granted="$(_zbuild_permission_args)"
_granted="$(grep -A1 -xF -- '--add-dir' <<< "$_granted" | grep -vxF -e '--add-dir' -e '--' | sort)"
assert_eq "[PW1] the call is given the repository, its scratch and the artifacts, never the state folder" \
    "$(printf '%s\n' "$ZBUILD_ARTIFACT_DIR" "$ZBUILD_REPO_ROOT" "$ZBUILD_STAGE_SCRATCH" | sort)" "$_granted"
# #1961: measured on CLI 2.1.241 — with repo+scratch alone the design stage's
# write to <artifacts>/design.md is REFUSED; with this root it lands.
if grep -qxF "$ZBUILD_ARTIFACT_DIR" <<< "$(grep -A1 -xF -- '--add-dir' <<< "$_args" | grep -vxF -- '--add-dir')"; then
    assert_pass "[SPEC-2] P1: spawn grants ZBUILD_ARTIFACT_DIR via --add-dir (#1961)"
else
    assert_fail "[SPEC-2] P1: spawn grants ZBUILD_ARTIFACT_DIR via --add-dir (#1961)" "args: $_args"
fi

# The inert key must not come back: a future edit re-adding it would read as a
# grant and silently be none.
if jq -e '.permissions | has("allowedDirectories")' "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" >/dev/null 2>&1; then
    assert_fail "[SPEC-2] P1: settings file carries no inert allowedDirectories key (P2b)" \
        "the key is ignored by the CLI and must not masquerade as the grant"
else
    assert_pass "[SPEC-2] P1: settings file carries no inert allowedDirectories key (P2b)"
fi

unset ZBUILD_STAGE_SCRATCH ZBUILD_REPO_ROOT ZBUILD_ARTIFACT_DIR

# ─── P2: SPEC-2 — scratch fallback when ZBUILD_STAGE_SCRATCH unset ───────────
unset ZBUILD_STAGE_SCRATCH
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo-p2"
mkdir -p "$ZBUILD_REPO_ROOT"
: > "$ZBUILD_EVENTS_JSONL"

_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
set +e
_zbuild_build_permissions_settings
rc_p2=$?
set -e

assert_eq "[SPEC-2] P2: fallback path returns rc=0" "0" "$rc_p2"
if [[ -f "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" ]]; then
    assert_pass "[SPEC-2] P2: settings file still written on scratch fallback"
else
    assert_fail "[SPEC-2] P2: settings file still written on scratch fallback" ""
fi

fallback_evt="$(grep '"router.permissions.scratch_fallback"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | wc -l | tr -d ' ' || echo 0)"
if [[ "$fallback_evt" -gt 0 ]]; then
    assert_pass "[SPEC-2] P2: scratch_fallback event emitted"
else
    assert_fail "[SPEC-2] P2: scratch_fallback event emitted" "event not found"
fi

unset ZBUILD_REPO_ROOT

# ─── P3: SPEC-3 — spawn refusal when scratch dir is not writable ─────────────
# Use a read-only scratch dir so the settings file write fails.
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch-p3-readonly"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo-p3"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_REPO_ROOT"
chmod -w "$TEST_TEMP_DIR/scratch-p3-readonly"

_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
set +e
_zbuild_build_permissions_settings 2>/dev/null
rc_p3=$?
set -e
chmod +w "$TEST_TEMP_DIR/scratch-p3-readonly"

if [[ "$rc_p3" -ne 0 ]]; then
    assert_pass "[SPEC-3] P3: unwritable scratch causes rc≠0 (spawn refusal)"
else
    assert_fail "[SPEC-3] P3: unwritable scratch should cause rc≠0 (spawn refusal)" "rc=$rc_p3"
fi

unset ZBUILD_STAGE_SCRATCH ZBUILD_REPO_ROOT

# ─── P3b: SPEC-3 — jq unavailable refuses the spawn, never bypasses ─────────
# The file header claims "missing jq causes spawn refusal (rc≠0), not silent
# bypass", and nothing exercised it: P3 refuses via an unwritable dir, P4 greps
# for a flag. A future edit that fell back instead of failing would keep both
# green while the stated SPEC-3 clause silently stopped being true.
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch-p3b"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo-p3b"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_REPO_ROOT"
_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
set +e
( PATH="/nonexistent-for-jq-probe"; _zbuild_build_permissions_settings ) 2>/dev/null
rc_p3b=$?
set -e
if [[ "$rc_p3b" -ne 0 ]]; then
    assert_pass "[SPEC-3] P3b: jq unavailable refuses the spawn (rc≠0)"
else
    assert_fail "[SPEC-3] P3b: jq unavailable must refuse the spawn" "rc=$rc_p3b"
fi
unset ZBUILD_STAGE_SCRATCH ZBUILD_REPO_ROOT

# ─── P4: SPEC-4 — no dangerously-skip-permissions in core/router/ ────────────
_skips="$(grep -rn 'dangerously-skip-permissions' "$REPO_ROOT/core/router/" \
    | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' || true)"
if [[ -z "$_skips" ]]; then
    assert_pass "[SPEC-4] P4: no non-comment dangerously-skip-permissions in core/router/"
else
    assert_fail "[SPEC-4] P4: dangerously-skip-permissions found in core/router/" "$_skips"
fi

# ─── P5: SPEC-2 — _zbuild_permission_args emits correct tokens ───────────────
export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/scratch-p5"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo-p5"
mkdir -p "$ZBUILD_STAGE_SCRATCH" "$ZBUILD_REPO_ROOT"

_ZBUILD_PERMISSIONS_SETTINGS_FILE=""
_zbuild_build_permissions_settings

_perm_args="$(_zbuild_permission_args)"
if grep -qx -- "--permission-mode" <<< "$_perm_args"; then
    assert_pass "[SPEC-2] P5: _zbuild_permission_args emits --permission-mode"
else
    assert_fail "[SPEC-2] P5: _zbuild_permission_args emits --permission-mode" "args: $_perm_args"
fi
if grep -qx -- "bypassPermissions" <<< "$_perm_args"; then
    assert_pass "[SPEC-2] P5: _zbuild_permission_args emits the never-ask mode"
else
    assert_fail "[SPEC-2] P5: _zbuild_permission_args emits the never-ask mode" "args: $_perm_args"
fi
if grep -qx -- "--settings" <<< "$_perm_args"; then
    assert_pass "[SPEC-2] P5: _zbuild_permission_args emits --settings"
else
    assert_fail "[SPEC-2] P5: _zbuild_permission_args emits --settings" "args: $_perm_args"
fi

# ─── P7 [SPEC-5][change] the spawn is never able to ASK (#2180) ─────────────
# An unattended spawn has no human to approve anything, so any mode that can
# ask is a mode that silently refuses. acceptEdits pre-approves the Edit tool
# and nothing else: MEASURED on CLI 2.1.278, `bash <script>` under acceptEdits
# comes back "required approval and was denied, so it never executed". On
# #1841 run 35720879137 the builder asked to run one test 22 times and was
# refused 17; design was refused a `cat` of its own restored artifact.
print_test_section "[SPEC-5][change] the spawn posture cannot ask a question"

export ZBUILD_STAGE_SCRATCH="$TEST_TEMP_DIR/p7-scratch"; mkdir -p "$ZBUILD_STAGE_SCRATCH"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/p7-repo"; mkdir -p "$ZBUILD_REPO_ROOT"
_zbuild_build_permissions_settings >/dev/null 2>&1
_p7_args="$(_zbuild_permission_args)"
_p7_mode="$(printf '%s\n' "$_p7_args" | grep -A1 -x -- '--permission-mode' | tail -1)"
assert_eq "[SPEC-5] P7: the permission mode never prompts" "bypassPermissions" "$_p7_mode"
if grep -qx -- "acceptEdits" <<< "$_p7_args"; then
    assert_fail "[SPEC-5] P7: acceptEdits is gone — it can only pre-approve Edit, so Bash still asks" \
        "args: $_p7_args"
else
    assert_pass "[SPEC-5] P7: acceptEdits is gone — it can only pre-approve Edit, so Bash still asks"
fi
# P8/P9 measured: under the never-ask mode the Edit(//abs) deny rule is STILL
# honoured, for the Edit tool AND for a Bash write to the same path. The write
# boundary is therefore unchanged — assert the rules still ship.
export ZBUILD_PERMISSION_DENY_EDIT="$ZBUILD_REPO_ROOT/owned-by-another-stage.sh"
_zbuild_build_permissions_settings >/dev/null 2>&1
assert_eq "[SPEC-5] P8: write ownership still ships with the never-ask posture" \
    "Edit(/$ZBUILD_REPO_ROOT/owned-by-another-stage.sh)" \
    "$(jq -r '.permissions.deny[0]' "$_ZBUILD_PERMISSIONS_SETTINGS_FILE" 2>/dev/null)"
unset ZBUILD_PERMISSION_DENY_EDIT

unset ZBUILD_STAGE_SCRATCH ZBUILD_REPO_ROOT

# ─── PW2 (ADR-058 §3): the call may not write the run's state ─────────────────
# Under bypassPermissions --add-dir limits nothing: only deny rules refuse a
# write (P8/P9). Everything in the state folder but the artifacts and the call's
# own scratch is denied; those two are not.
_S="$TEST_TEMP_DIR/pw2-state"
mkdir -p "$_S/runtime/dispatched" "$_S/artifacts" "$_S/scratch/me" "$_S/scratch/other" "$_S/stage-inputs"
: > "$_S/pipeline-state.json"; : > "$_S/events.jsonl"
_pw2_deny="$(ZBUILD_STATE_DIR="$_S" ZBUILD_STAGE_SCRATCH="$_S/scratch/me" ZBUILD_ARTIFACT_DIR="$_S/artifacts" \
    bash -c 'source "$1"; source "$2"; _zbuild_build_permissions_settings >/dev/null 2>&1 \
        && jq -r ".permissions.deny[]" "$_ZBUILD_PERMISSIONS_SETTINGS_FILE"' _ \
    "$REPO_ROOT/scripts/lib/helpers.sh" "$REPO_ROOT/core/router/permissions.sh")"
assert_contains "[PW2] (guard) the deny list was built" "$_pw2_deny" "Read("
for _want in "Edit(/$_S/pipeline-state.json)" "Edit(/$_S/events.jsonl)" "Edit(/$_S/runtime/**)" \
             "Edit(/$_S/stage-inputs/**)" "Edit(/$_S/scratch/other/**)"; do
    if grep -qxF -- "$_want" <<< "$_pw2_deny"; then assert_pass "[PW2] denied: ${_want#"Edit(/$_S/"}"
    else assert_fail "[PW2] denied: ${_want#"Edit(/$_S/"}" "deny: $_pw2_deny"; fi
done
_pw2_open=""
while IFS= read -r _r; do
    case "$_r" in "Edit(/$_S)"|"Edit(/$_S/**)"|"Edit(/$_S/*)"|"Edit(/$_S/artifacts"*|"Edit(/$_S/scratch)"|"Edit(/$_S/scratch/**)"|"Edit(/$_S/scratch/*)"|"Edit(/$_S/scratch/me"*) _pw2_open+="$_r " ;; esac
done <<< "$_pw2_deny"
assert_eq "[PW2] no rule covers the artifacts or the call's own scratch" "" "$_pw2_open"
# PW3: what the engine writes later is denied before it exists — a signal file
# (.abort.signal, .throttled.<stage>.signal), any engine file with a dot, the
# saved copies, runtime itself (rm/mv of the folder), the cost ledger, and the
# issue's other runs; runtime stays denied when scratch falls back to it.
_S3="$TEST_TEMP_DIR/runs/pw3"; mkdir -p "$_S3/artifacts" "$_S3/scratch/me" "$_S3/runtime" "$TEST_TEMP_DIR/runs/older/runtime"
_pw3() { ZBUILD_STATE_DIR="$_S3" ZBUILD_STAGE_SCRATCH="$1" ZBUILD_ARTIFACT_DIR="$_S3/artifacts" \
    ZBUILD_COST_LEDGER="$TEST_TEMP_DIR/ledger.jsonl" \
    bash -c 'source "$1"; source "$2"; _zbuild_build_permissions_settings >/dev/null 2>&1 \
        && jq -r ".permissions.deny[]" "$_ZBUILD_PERMISSIONS_SETTINGS_FILE"' _ \
    "$REPO_ROOT/scripts/lib/helpers.sh" "$REPO_ROOT/core/router/permissions.sh"; }
_pw3_deny="$(_pw3 "$_S3/scratch/me" || true)"
for _want in "Edit(/$_S3/.*)" "Edit(/$_S3/*.*)" "Edit(/$_S3/saved/**)" "Edit(/$_S3/saved)" \
             "Edit(/$_S3/runtime)" "Edit(/$_S3/cycle-*/**)" "Edit(/$TEST_TEMP_DIR/ledger.jsonl)" \
             "Edit(/$TEST_TEMP_DIR/runs/older/**)"; do
    if grep -qxF -- "$_want" <<< "$_pw3_deny"; then assert_pass "[PW3] denied before it exists: ${_want#Edit(/}"
    else assert_fail "[PW3] denied before it exists: ${_want#Edit(/}" "deny: $_pw3_deny"; fi
done
if grep -qxF -- "Edit(/$_S3/runtime/**)" <<< "$(_pw3 "$_S3/runtime")"; then assert_pass "[PW3] runtime stays denied when scratch falls back to it"
else assert_fail "[PW3] runtime stays denied when scratch falls back to it"; fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
