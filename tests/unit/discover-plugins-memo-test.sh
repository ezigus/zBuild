#!/usr/bin/env bash
# discover_plugins must not re-validate an unchanged tree on every call.
#
# Measured with an already-warm manifest cache:
#   validate_manifest  39ms each
#   discover_plugins   1.47s per call (it validates all ~56 plugins, every time)
#
# template-resolvability-preflight-test.sh resolves 19 leaves across 2 templates
# = 38 calls = ~56s, which is the whole of its remaining 66s block after the
# read-cache fix. The tree does not change between those 38 calls.
#
# Same shape as the yaml cache before it: the memo must be filled in a shell the
# later subshells descend from, because callers consume discovery through
# `< <(…)` and resolve_stage_plugin wraps that in `$( )`.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# discovery.sh reads _ZBUILD_ROOT at source time for its default root.
_ZBUILD_ROOT="$REPO_ROOT"
# shellcheck source=../../core/plugin-registry/manifest-validation.sh
source "$REPO_ROOT/core/plugin-registry/manifest-validation.sh"
# shellcheck source=../../core/plugin-registry/discovery.sh
source "$REPO_ROOT/core/plugin-registry/discovery.sh"

print_test_header "discover_plugins memoises an unchanged tree"
setup_test_env "discover-plugins-memo"

# ─── SPEC-1: GUARD — the answer is identical cached vs uncached ───────────
_fresh="$(ZBUILD_PLUGIN_DISCOVERY_CACHE=0 discover_plugins "$REPO_ROOT/plugins" 2>/dev/null | sort)"
_first="$(discover_plugins "$REPO_ROOT/plugins" 2>/dev/null | sort)"
assert_eq "[SPEC-1] GUARD: the memoised list equals the uncached list" "$_fresh" "$_first"
assert_gt "[SPEC-1] GUARD: and it is a real, non-empty list" \
    "$(printf '%s\n' "$_first" | grep -c . || true)" "0"

# ─── SPEC-2: a repeat call in the same shell does not re-walk ─────────────
# Timed in THIS shell, not in $( ): a command substitution would discard the
# memo and both calls would measure a cold cache — the trap that produced a
# convincing false red earlier in this work.
discover_plugins "$REPO_ROOT/plugins" >/dev/null 2>&1 || true   # warm
_a="$EPOCHREALTIME"; discover_plugins "$REPO_ROOT/plugins" >/dev/null 2>&1 || true
_b="$EPOCHREALTIME"
_repeat_ms="$(awk -v a="$_a" -v b="$_b" 'BEGIN{printf "%d",(b-a)*1000}')"
assert_eq "[SPEC-2] a warm repeat call costs under 100ms (was ~1470ms)" \
    "1" "$(awk -v m="$_repeat_ms" 'BEGIN{print (m<100)?1:0}')"

# ─── SPEC-3: GUARD — a different tree gets its own answer ────────────────
_alt="$TEST_TEMP_DIR/altplugins/tool/solo"
mkdir -p "$_alt"
cp "$REPO_ROOT/plugins/tool/persist/manifest.yaml" "$_alt/manifest.yaml"
sed -i.bak 's/^id: .*/id: solo/' "$_alt/manifest.yaml"; rm -f "$_alt/manifest.yaml.bak"
_altlist="$(discover_plugins "$TEST_TEMP_DIR/altplugins" 2>/dev/null)"
assert_eq "[SPEC-3] GUARD: a different plugins root resolves to its own tree" \
    "$_alt" "$_altlist"

# ─── SPEC-4..8 (ADR-065 §5): the memo survives a subshell and a new process ──
# Callers resolve stages inside `$( )`, where an in-shell memo dies, so a test
# or a plugin process that never warms it walked and re-validated every
# manifest on every lookup: 10,009 programs in stage-resolution-parity-test.sh.
# The walk's answer is kept in a file next to the run's state; it is reused
# only while nothing under the plugins tree or the validator code is newer.
_ft="$TEST_TEMP_DIR/ftree"; mkdir -p "$_ft/tool"
for _p in persist secret-scan-lib teardown; do
    [[ -d "$REPO_ROOT/plugins/tool/$_p" ]] && cp -R "$REPO_ROOT/plugins/tool/$_p" "$_ft/tool/$_p"
done
_WALKS="$TEST_TEMP_DIR/walks"; : > "$_WALKS"
eval "$(declare -f validate_manifest | sed '1s/^validate_manifest/_orig_validate_manifest/')"
validate_manifest() { printf 'x\n' >> "$_WALKS"; _orig_validate_manifest "$@"; }
_nwalk() { wc -l < "$_WALKS" | tr -d ' '; }
_cold() { ( discovery_cache_flush_memory 2>/dev/null || { _ZBUILD_DISCOVERY_CACHE=(); _ZBUILD_DISCOVERY_SHAPE=(); }; discover_plugins "$_ft" 2>/dev/null | sort ); }
_n_manifests="$(find "$_ft" -name manifest.yaml | wc -l | tr -d ' ')"

_l1="$(_cold)"; _w1="$(_nwalk)"
assert_eq "[SPEC-4] the first cold lookup walks the tree (validates each manifest once)" "$_n_manifests" "$_w1"
_l2="$(_cold)"
assert_eq "[SPEC-4] a second cold lookup, in a new subshell, does not walk again" "$_w1" "$(_nwalk)"
assert_eq "[SPEC-4] …and gives the same answer" "$_l1" "$_l2"
_l2b="$(bash -c "source '$REPO_ROOT/scripts/lib/helpers.sh'; _ZBUILD_ROOT='$REPO_ROOT'; source '$REPO_ROOT/core/plugin-registry/manifest-validation.sh'; source '$REPO_ROOT/core/plugin-registry/discovery.sh'; discover_plugins '$_ft' 2>/dev/null | sort")"
assert_eq "[SPEC-5] a new process gets the same answer from the memo" "$_l1" "$_l2b"

# An edited manifest is newer than the memo: the next lookup walks and sees it.
_victim="$(printf '%s\n' "$_l1" | head -1)"   # sigpipe-ok: test-only, printf of a short list
sleep 0.01
printf 'id: \n' > "$_victim/manifest.yaml"
_l3="$(_cold)"
assert_eq "[SPEC-6] after a manifest is edited in place the lookup walks again" "1" "$(( $(_nwalk) > _w1 ))"
assert_eq "[SPEC-6] …and the now-invalid plugin is gone from the answer" "0" "$(grep -cxF "$_victim" <<< "$_l3" || true)"
_w3="$(_nwalk)"
# A changed plugin source file (requires.core is resolved from it) also walks.
_src="$(find "$_ft" -name '*.sh' -not -path '*/tests/*' | head -1)"   # sigpipe-ok: test-only
sleep 0.01; printf '\n' >> "$_src"
_cold >/dev/null
assert_eq "[SPEC-7] after a plugin's source changes the lookup walks again" "1" "$(( $(_nwalk) > _w3 ))"
_w4="$(_nwalk)"
discovery_cache_flush
_cold >/dev/null
assert_eq "[SPEC-8] discovery_cache_flush drops the file memo too" "1" "$(( $(_nwalk) > _w4 ))"
_w5="$(_nwalk)"
( ZBUILD_PLUGIN_DISCOVERY_CACHE=0 discover_plugins "$_ft" >/dev/null 2>&1 )
assert_eq "[SPEC-8] ZBUILD_PLUGIN_DISCOVERY_CACHE=0 always walks" "1" "$(( $(_nwalk) > _w5 ))"

# ─── SPEC-9: ZBUILD_DISCOVERY_MEMO_DIR shares the memo between processes ─────
# Every test file has its own data root, so each paid one full walk (~1,300
# processes) before its memo existed. scripts/run-tests.sh points the whole run
# at one memo directory; freshness still decides every reuse.
_shared="$TEST_TEMP_DIR/shared-memo"; : > "$_WALKS"
_proc() {   # <data root> — a fresh process with its own data root
    ZBUILD_DATA_ROOT="$1" ZBUILD_DISCOVERY_MEMO_DIR="$_shared" bash -c "
        source '$REPO_ROOT/scripts/lib/helpers.sh'; _ZBUILD_ROOT='$REPO_ROOT'
        source '$REPO_ROOT/core/plugin-registry/manifest-validation.sh'
        source '$REPO_ROOT/core/plugin-registry/discovery.sh'
        eval \"\$(declare -f validate_manifest | sed '1s/^validate_manifest/_o_vm/')\"
        validate_manifest() { printf 'x\\n' >> '$_WALKS'; _o_vm \"\$@\"; }
        unset ZBUILD_STATE_DIR
        discover_plugins '$_ft' 2>/dev/null | sort"
}
_s1="$(_proc "$TEST_TEMP_DIR/dr1")"; _sw1="$(_nwalk)"
_s2="$(_proc "$TEST_TEMP_DIR/dr2")"
assert_eq "[SPEC-9] a process with another data root reuses the shared memo (no walk)" "$_sw1" "$(_nwalk)"
assert_eq "[SPEC-9] …with the same answer" "$_s1" "$_s2"
assert_eq "[SPEC-9] …and the first process did walk" "1" "$(( _sw1 > 0 ))"

# ─── SPEC-10: a warm lookup costs one process, the tree check's find ─────────
# The check was `find | sort | tr` inside a `$( )`: four processes on every
# lookup, memo hit or not. A different find order only re-walks.
_ft10="$TEST_TEMP_DIR/ftree10"; mkdir -p "$_ft10/tool"
cp -R "$REPO_ROOT/plugins/tool/persist" "$REPO_ROOT/plugins/tool/teardown" "$_ft10/tool/"
cat > "$TEST_TEMP_DIR/warm.sh" <<EOF
source '$REPO_ROOT/scripts/lib/helpers.sh'; _ZBUILD_ROOT='$REPO_ROOT'
source '$REPO_ROOT/core/plugin-registry/manifest-validation.sh'
source '$REPO_ROOT/core/plugin-registry/discovery.sh'
ZBUILD_DISCOVERY_MEMO_DIR='$TEST_TEMP_DIR/warm-memo'
discover_plugins '$_ft10' >/dev/null 2>&1
discover_plugins '$_ft10' >/dev/null 2>&1
EOF
# The one-call script gets its own memo directory, so both scripts walk once.
sed -e '$d' -e 's|warm-memo|warm-memo-1|' "$TEST_TEMP_DIR/warm.sh" > "$TEST_TEMP_DIR/warm1.sh"
_w10="$(
    # shellcheck source=../../tests/lib/fork-census.sh
    source "$REPO_ROOT/tests/lib/fork-census.sh"
    fork_census_traced "$TEST_TEMP_DIR/w2.trace" bash "$TEST_TEMP_DIR/warm.sh"
    fork_census_traced "$TEST_TEMP_DIR/w1.trace" bash "$TEST_TEMP_DIR/warm1.sh"
    printf '%s' $(( $(fork_census_processes "$TEST_TEMP_DIR/w2.trace") - $(fork_census_processes "$TEST_TEMP_DIR/w1.trace") ))
)"
assert_eq "[SPEC-10] a warm lookup costs one process (find)" "1" "$_w10"

# ─── SPEC-11: a flush drops only its own root's memo (review on #2403) ───────
# The memo directory is shared by every file of a test run, so a flush that
# wiped it made every other file pay its walk again.
_sh11="$TEST_TEMP_DIR/memo11"
_ftb="$TEST_TEMP_DIR/ftree11b"; mkdir -p "$_ftb/tool"; cp -R "$REPO_ROOT/plugins/tool/teardown" "$_ftb/tool/"
(
    export ZBUILD_DISCOVERY_MEMO_DIR="$_sh11"; unset ZBUILD_STATE_DIR
    discover_plugins "$_ft10" >/dev/null 2>&1; discover_plugins "$_ftb" >/dev/null 2>&1
    discovery_cache_flush "$_ft10"
    _n=0 _other=0
    for _f in "$_sh11"/*; do
        [[ -f "$_f" ]] || continue
        _n=$((_n + 1))
        IFS= read -r _k < "$_f" || true
        [[ "$_k" == "$_ftb"$'\034'* ]] && _other=$((_other + 1))
    done
    printf '%s|%s' "$_n" "$_other"
) > "$TEST_TEMP_DIR/s11.out" || true
assert_eq "[SPEC-11] flushing one root keeps the other root's memo (1 file left, and it is the other root's)" "1|1" "$(cat "$TEST_TEMP_DIR/s11.out")"

# ─── SPEC-12: under a long engine path each tree keeps its own memo ──────────
# A run's test stage runs the engine from a deep path: a memo file named by a
# cut of its key kept only the engine path, so every tree shared one file and
# each lookup overwrote the last (ADR-065 §5).
_sh12="$TEST_TEMP_DIR/memo12"
_long12="$TEST_TEMP_DIR/$(printf 'a%.0s' {1..80})/$(printf 'b%.0s' {1..80})/$(printf 'c%.0s' {1..80})"
mkdir -p "$_long12"; ln -s "$REPO_ROOT" "$_long12/engine"
(
    export ZBUILD_DISCOVERY_MEMO_DIR="$_sh12"; unset ZBUILD_STATE_DIR
    _ZBUILD_ROOT="$_long12/engine"
    discover_plugins "$_ft10" >/dev/null 2>&1; discover_plugins "$_ftb" >/dev/null 2>&1
    _n=0 _keys=""
    for _f in "$_sh12"/*; do
        [[ -f "$_f" ]] || continue
        _n=$((_n + 1)); IFS= read -r _k < "$_f" || true; _keys+="${_k%%$'\034'*};"
    done
    printf '%s|%s' "$_n" "$_keys"
) > "$TEST_TEMP_DIR/s12.out" || true
_s12="$(cat "$TEST_TEMP_DIR/s12.out")"
assert_eq "[SPEC-12] two plugin trees under a long engine path leave two memo files" "2" "${_s12%%|*}"
assert_contains "[SPEC-12] ...one of them the first tree's, not overwritten by the second's" "${_s12#*|}" "$_ft10;"
# The checksum is the shell's own: with no program to be found, each long key
# still gets its own name.
_s12n="$( PATH="$TEST_TEMP_DIR/no-programs"; _ZBUILD_ROOT="$_long12/engine"
    _a="$(_discovery_memo_file "$_ft10"$'\034')"; _b="$(_discovery_memo_file "$_ftb"$'\034')"
    [[ "${_a##*/}" =~ ^memo-[0-9a-f]{8}-[0-9]+$ && "$_a" != "$_b" ]] && printf named; true )"
assert_eq "[SPEC-12] ...each named by the shell, with no program run" "named" "$_s12n"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
