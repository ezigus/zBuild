#!/usr/bin/env bash
# Tests: the manifest index (#2152, ADR-065 §3/§4) — one find + one awk fill the
# yaml memo and _inputs_scan_manifests in the parent shell.
#
# SPEC-1: equivalence — for every manifest under plugins/ AND an adversarial
#         corpus, for every indexed key, manifest_index_get is byte- and
#         rc-identical to _yaml_get_uncached. This is the guard against a second
#         parser drifting from the first.
# SPEC-2: the index is built with exactly one find and one awk.
# SPEC-3: _inputs_scan_manifests filled in the parent serves _inputs_stage_manifest
#         from a $( ) with zero awk; tests/ manifests are excluded; first
#         occurrence wins; re-sourcing input-resolve.sh keeps the fill.
# SPEC-4: yaml_cache_flush clears the index and the input-resolve maps; the
#         ZBUILD_YAML_CACHE=0 kill switch bypasses the index.
# SPEC-5: <root> and <root>/ are one index; so are <a>//<b> and <a>/<b> — the
#         runner fills from the env's spelling ($TMPDIR ends in /), lifecycle.sh
#         reads with `cd && pwd`'s, and a miss rebuilt the index 519 times in one
#         test file. The memos (index, input-resolve maps, yaml_get) all hit.
# SPEC-6: absent key → 0 bytes rc 0; `key:` → one newline; a path outside the
#         root → rc 1 (the lazy path, unchanged; rc is binary, ADR-054 §4).
# SPEC-7: sourcing core/pipeline/runner.sh forks ≤ 400 awk (was 1,050).
# SPEC-9: a plugin dir that is a symlink under the root (fixture_link_personas
#         links the real personas in) is indexed like any other — its reads
#         went to awk on every call.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "manifest index — one pass fills the memos in the parent shell (#2152)"
setup_test_env "manifest-index"

# shellcheck disable=SC1091
source "$REPO_ROOT/core/plugin-registry/manifest-validation.sh"
if ! declare -F manifest_index_load >/dev/null 2>&1; then
    assert_fail "[SPEC-0] manifest_index_load is defined" "missing — core/plugin-registry/manifest-index.sh not sourced by manifest-validation.sh"
    print_test_results; exit 1
fi
assert_pass "[SPEC-0] manifest_index_load is defined"

# file-backed counters: the work may run in a subshell
AWKS="$TEST_TEMP_DIR/awks"; FINDS="$TEST_TEMP_DIR/finds"; : > "$AWKS"; : > "$FINDS"
awk()  { printf 'x\n' >> "$AWKS";  command awk  "$@"; }
find() { printf 'x\n' >> "$FINDS"; command find "$@"; }
_n() { wc -l < "$1" | tr -d ' '; }

# ─── adversarial corpus ──────────────────────────────────────────────────────
# A clean spelling of the temp dir ($TMPDIR may end in /): SPEC-5 builds the
# doubled one itself, and the expected paths below are the clean ones.
_tt="$TEST_TEMP_DIR"; while [[ "$_tt" == *//* ]]; do _tt="${_tt//\/\//\/}"; done
CORPUS="$_tt/corpus"
_m() { mkdir -p "$CORPUS/$1"; printf '%b' "$2" > "$CORPUS/$1/manifest.yaml"; }
_m agent/a1 'id: a1\nname: Demo Plugin   # trailing comment\nkind: agent\nversion: 1.0.0\nsummary:\nname_quoted: "has spaces"\npersona:\n  role: a|b\n  perspective: |\n    block\nhooks:\n  run: run_a1\n  cleanup: '"'"'quoted single'"'"'\nprovides:\n  role: builder\n  result_contract: 3\n  alias: b\n'
_m agent/a2 'id: a2\nid: a2-dup\nkind: agent\nhooks:\n  run: first\nhooks:\n  run: second\nprovides:\n  deep:\n    deeper:\n      role: depth4\n'
_m agent/a3 'id:a3\nname: trailing spaces   \nkind: "#not-a-comment"\nversion: "unterminated\nsummary: value: with: colons | and pipes\nplatform: darwin\npersona: inline\nhooks:\n# a column-0 comment inside the block\n- a column-0 list item inside the block\n  run: still_in_block\nprovides:\n  role: rolename\nrole: top-level-role\n'
_m agent/a4 'id: a4\r\nkind: agent\r\nhooks:\r\n  run: crlf\r\n'
_m agent/a5 'id: a5\nkind: tool\nconvergence: gate\ncapabilities:\n  empty_diff_legitimate: true\nconfig:\n  tier_default: T1\nhooks:\n  run: no_trailing_newline'
_m agent/a6 ''
_m agent/a7 'id: a7\nsummary: >-\nname: >\nversion: |+\nkind: |-\n'
_m tool/t1 'id: t1\nkind: tool\nprovides:\n  role: tester\n'
mkdir -p "$CORPUS/tool/t1/tests"; printf 'id: t1\nkind: tool\nprovides:\n  role: tester\n' > "$CORPUS/tool/t1/tests/manifest.yaml"

# ─── SPEC-1: equivalence ─────────────────────────────────────────────────────
print_test_section "SPEC-1: index == _yaml_get_uncached, byte for byte, for every manifest and key"
_equiv_root() {
    local root="$1" label="$2" mism=0 detail="" f k a b ra rb
    yaml_cache_flush
    manifest_index_load "$root"
    while IFS= read -r f; do
        for k in "${_ZBUILD_MIDX_KEYS[@]}"; do
            a="$(_yaml_get_uncached "$f" "$k" | od -c)"; ra="${PIPESTATUS[0]}"
            b="$(manifest_index_get "$f" "$k" | od -c)"; rb="${PIPESTATUS[0]}"
            if [[ "$a" != "$b" || "$ra" != "$rb" ]]; then
                mism=$((mism + 1)); detail+="${f#"$root"/}:$k uncached=[$(_yaml_get_uncached "$f" "$k" | tr '\n' '~')] rc=$ra index=[$(manifest_index_get "$f" "$k" | tr '\n' '~')] rc=$rb; "
            fi
        done
    done < <(command find "$root" -name manifest.yaml -type f | sort)
    if [[ "$mism" -eq 0 ]]; then assert_pass "[SPEC-1] $label: every manifest × ${#_ZBUILD_MIDX_KEYS[@]} keys identical"; else assert_fail "[SPEC-1] $label: $mism mismatch(es)" "$detail"; fi
}
_equiv_root "$CORPUS" "adversarial corpus"
_equiv_root "$REPO_ROOT/plugins" "the real plugins/ tree"
_n_keys="${#_ZBUILD_MIDX_KEYS[@]}"
if (( _n_keys >= 16 )); then assert_pass "[SPEC-1] the index covers the 12 prewarm keys plus provides.alias, convergence, capabilities.empty_diff_legitimate, config.tier_default ($_n_keys)"; else assert_fail "[SPEC-1] key coverage" "only $_n_keys keys"; fi

# ─── SPEC-2: one find, one awk ───────────────────────────────────────────────
print_test_section "SPEC-2: the index is built with exactly one find and one awk"
yaml_cache_flush; : > "$AWKS"; : > "$FINDS"
manifest_index_load "$CORPUS"
assert_eq "[SPEC-2] one awk for ${_n_keys} keys × $(command find "$CORPUS" -name manifest.yaml | wc -l | tr -d ' ') manifests" "1" "$(_n "$AWKS")"
assert_eq "[SPEC-2] one find" "1" "$(_n "$FINDS")"
manifest_index_load "$CORPUS"
assert_eq "[SPEC-2] a second load of the same root forks nothing" "1|1" "$(_n "$AWKS")|$(_n "$FINDS")"

# ─── SPEC-3: input-resolve is served from the parent fill ────────────────────
print_test_section "SPEC-3: _inputs_scan_manifests filled in the parent serves \$( ) callers with zero awk"
# shellcheck disable=SC1091
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
yaml_cache_flush; : > "$AWKS"
_inputs_scan_manifests "$CORPUS"
_fill_awks="$(_n "$AWKS")"
if (( _fill_awks <= 1 )); then assert_pass "[SPEC-3] the fill itself is one pass ($_fill_awks awk)"; else assert_fail "[SPEC-3] the fill is one pass" "$_fill_awks awks"; fi
: > "$AWKS"
# ADR-078: a stage's file names the plugin it runs; the plugin is found by its id.
ST="$TEST_TEMP_DIR/stages"; mkdir -p "$ST"
printf 'id: build\nruns: a1\n' > "$ST/build.yaml"; printf 'id: test\nruns: t1\n' > "$ST/test.yaml"; printf 'id: a5\nruns: a5\n' > "$ST/a5.yaml"
export ZBUILD_STAGES_ROOT="$ST"
_m1="$(zb_stage_plugin_dir_v _d build "$CORPUS"; printf '%s' "$_d")"; _m2="$(zb_stage_plugin_dir_v _d test "$CORPUS"; printf '%s' "$_d")"; _m3="$(zb_stage_plugin_dir_v _d a5 "$CORPUS"; printf '%s' "$_d")"
assert_eq "[SPEC-3] three \$( ) lookups fork zero awk" "0" "$(_n "$AWKS")"
assert_eq "[SPEC-3] stage → the plugin its runs: names, by id" "$CORPUS/agent/a1" "$_m1"
assert_eq "[SPEC-3] a tests/ manifest is never a producer" "$CORPUS/tool/t1" "$_m2"
assert_eq "[SPEC-3] a stage named as its plugin finds it" "$CORPUS/agent/a5" "$_m3"
assert_eq "[SPEC-3] a duplicated id keeps its first occurrence" "$CORPUS/agent/a2/manifest.yaml" "${_IR_BY_ID[a2]:-}"
assert_eq "[SPEC-3] no role map: roles are gone (ADR-078)" "gone" "$(declare -p _IR_BY_ROLE >/dev/null 2>&1 && echo there || echo gone)"
# shellcheck disable=SC1091
source "$REPO_ROOT/core/pipeline/input-resolve.sh"
: > "$AWKS"
_m1b="$(zb_stage_plugin_dir_v _d build "$CORPUS"; printf '%s' "$_d")"
assert_eq "[SPEC-3] re-sourcing input-resolve.sh keeps the fill (route.sh re-sources it lazily)" "0|$CORPUS/agent/a1" "$(_n "$AWKS")|$_m1b"
unset ZBUILD_STAGES_ROOT

# ─── SPEC-4: flush and the kill switch ───────────────────────────────────────
print_test_section "SPEC-4: yaml_cache_flush clears the index and the maps; ZBUILD_YAML_CACHE=0 bypasses"
yaml_cache_flush
assert_eq "[SPEC-4] flush empties the index" "0" "${#_ZBUILD_MIDX[@]}"
assert_eq "[SPEC-4] flush empties the input-resolve maps" "0|" "${#_IR_BY_ID[@]}|${_IR_SCAN_KEY:-}"
ZBUILD_YAML_CACHE=0
: > "$AWKS"
manifest_index_load "$CORPUS"
assert_eq "[SPEC-4] with the kill switch the index is not built" "0|0" "${#_ZBUILD_MIDX[@]}|$(_n "$AWKS")"
# review on #2155: with the kill switch the rows come straight from the build,
# whose row ORDER differs from the memo's — the maps must not depend on it.
_IR_BY_ID=(); _IR_SCAN_KEY=""
_inputs_scan_manifests "$CORPUS"
assert_eq "[SPEC-4] kill switch: id lookup still resolves" "$CORPUS/agent/a5/manifest.yaml" "${_IR_BY_ID[a5]:-}"
assert_eq "[SPEC-4] kill switch: every non-tests manifest with an id is mapped" \
    "$(command find "$CORPUS" -name manifest.yaml -not -path '*/tests/*' -exec grep -l '^id:' {} + | wc -l | tr -d ' ')" "${#_IR_BY_ID[@]}"
ZBUILD_YAML_CACHE=1

# ─── SPEC-5: root normalisation ──────────────────────────────────────────────
print_test_section "SPEC-5: <root> and <root>/ are one index"
yaml_cache_flush; : > "$AWKS"
manifest_index_load "$CORPUS/"; manifest_index_load "$CORPUS"
assert_eq "[SPEC-5] one build for both spellings" "1" "$(_n "$AWKS")"
CORPUS_DS="${CORPUS%/corpus}//corpus"
yaml_cache_flush; : > "$AWKS"
manifest_index_load "$CORPUS_DS"; manifest_index_load "$CORPUS"
assert_eq "[SPEC-5] <a>//<b> and <a>/<b> are one build" "1" "$(_n "$AWKS")"
assert_eq "[SPEC-5] a doubled-slash manifest path is served from the index" "0|a1" \
    "$(v="$(manifest_index_get "$CORPUS_DS/agent/a1/manifest.yaml" id)"; printf '%s|%s' "$?" "${v%$'\n'}")"
yaml_cache_flush; _inputs_scan_manifests "$CORPUS_DS"; : > "$AWKS"; : > "$FINDS"
_m5="$(ZBUILD_STAGES_ROOT="$ST"; zb_stage_plugin_dir_v _d build "$CORPUS"; printf '%s/manifest.yaml' "$_d")"
assert_eq "[SPEC-5] maps filled from <a>//<b> serve a \$( ) lookup of <a>/<b> with no rebuild" \
    "0|0|$CORPUS/agent/a1/manifest.yaml" "$(_n "$AWKS")|$(_n "$FINDS")|$_m5"
yaml_cache_flush; yaml_cache_prewarm "$CORPUS_DS"; : > "$AWKS"
_y5="$(yaml_get "$CORPUS/agent/a1/manifest.yaml" id)"
_y6="$(yaml_get "$CORPUS_DS/agent/a1/manifest.yaml" hooks.run)"
assert_eq "[SPEC-5] yaml_get of either spelling is served by a prewarm of the other (no awk)" \
    "0|a1|run_a1" "$(_n "$AWKS")|${_y5%$'\n'}|${_y6%$'\n'}"
yaml_cache_flush; yaml_cache_prewarm "$CORPUS"; : > "$AWKS"
_yv5=""; yaml_get_v _yv5 "$CORPUS_DS/agent/a1/manifest.yaml" kind; _yv5rc=$?
assert_eq "[SPEC-5] yaml_get_v of a doubled-slash path reads the value (served by the prewarm, no awk)" \
    "0|0|agent" "$(_n "$AWKS")|$_yv5rc|$_yv5"
yaml_cache_flush "$CORPUS_DS/agent/a1/manifest.yaml"
assert_eq "[SPEC-5] flushing one file by either spelling drops its cached keys" \
    "|set" "${_ZBUILD_YAML_RC["$CORPUS/agent/a1/manifest.yaml"$'\034'id]+set}|${_ZBUILD_YAML_RC["$CORPUS/agent/a2/manifest.yaml"$'\034'id]+set}"

# ─── SPEC-6: absent vs empty vs missing ──────────────────────────────────────
print_test_section "SPEC-6: absent → 0 bytes rc 0; empty → one newline; outside the root → rc 1"
yaml_cache_flush; manifest_index_load "$CORPUS"
_probe() { local out; out="$(manifest_index_get "$1" "$2" | od -An -c | tr -d ' \n')"; printf '%s|%s' "${PIPESTATUS[0]}" "$out"; }
assert_eq "[SPEC-6] absent key: rc 0, 0 bytes" "0|" "$(_probe "$CORPUS/tool/t1/manifest.yaml" summary)"
assert_eq "[SPEC-6] empty value: rc 0, one newline" '0|\n' "$(_probe "$CORPUS/agent/a1/manifest.yaml" summary)"
assert_eq "[SPEC-6] a path outside the root: rc 1" "1|" "$(_probe "$TEST_TEMP_DIR/nope.yaml" id)"
yaml_cache_flush; yaml_cache_prewarm "$CORPUS"
assert_eq "[SPEC-6] prewarm records absent keys as rc 0 empty (so a subshell lookup never re-parses)" "0" "${_ZBUILD_YAML_RC["$CORPUS/tool/t1/manifest.yaml"$'\034'summary]:-unset}"

# ─── SPEC-7: what sourcing the runner costs ──────────────────────────────────
print_test_section "SPEC-7: sourcing core/pipeline/runner.sh forks ≤ 400 awk"
_runner_awks="$(bash -c '
    AWKS="$1"; : > "$AWKS"
    awk() { printf "x\n" >> "$AWKS"; command awk "$@"; }
    source "$2/scripts/lib/helpers.sh" >/dev/null 2>&1
    source "$2/core/pipeline/runner.sh" >/dev/null 2>&1
    wc -l < "$AWKS" | tr -d " "
' _ "$TEST_TEMP_DIR/runner-awks" "$REPO_ROOT" 2>/dev/null)"
if [[ "$_runner_awks" =~ ^[0-9]+$ ]] && (( _runner_awks <= 400 )); then
    assert_pass "[SPEC-7] source runner.sh forks $_runner_awks awk (≤ 400; was 1,050)"
else
    assert_fail "[SPEC-7] source runner.sh forks ≤ 400 awk" "got ${_runner_awks:-?}"
fi

unset -f awk find
# ─── SPEC-8 (#2174): outputs.path is a LIST key filled by the same single awk ─
# Write ownership needs every plugin's declared output paths; parsing them
# with one awk per manifest per run cost +204 execs (ADR-065 says the count
# only goes down). The index already walks every manifest once.
print_test_section "SPEC-8: outputs.path lists every declared output, from the one pass"
_O="$TEST_TEMP_DIR/corpus-out/plugins"; mkdir -p "$_O/a" "$_O/b" "$_O/c"
printf 'id: a\noutputs:\n  - id: one\n    path: ${artifact_dir}/one.md\n    required: true\n  - id: two\n    path: "${artifact_dir}/two.json"\n    required: false\n    primary: true\nhooks:\n  run: x\n' > "$_O/a/manifest.yaml"
zb_test_stage_of "$_O/a/manifest.yaml"
printf 'id: b\nhooks:\n  run: x\n' > "$_O/b/manifest.yaml"
zb_test_stage_of "$_O/b/manifest.yaml"
printf 'id: c\ninputs:\n  - id: q\n    path: ${artifact_dir}/not-an-output.md\noutputs:\n  - id: only\n    path: ${artifact_dir}/only.md\nconfig:\n  path: ${artifact_dir}/nor-this.md\n' > "$_O/c/manifest.yaml"
zb_test_stage_of "$_O/c/manifest.yaml"
# SPEC-7 unset the counters; re-arm them for this section.
awk()  { printf 'x\n' >> "$AWKS";  command awk  "$@"; }
find() { printf 'x\n' >> "$FINDS"; command find "$@"; }
export ZBUILD_YAML_CACHE=1; yaml_cache_flush; : > "$AWKS"; : > "$FINDS"
manifest_index_load "$_O"
assert_eq "[SPEC-8] the list key is filled by the same one find + one awk" "1|1" "$(_n "$AWKS")|$(_n "$FINDS")"
assert_eq "[SPEC-8] every output path, required or not, quoted or not, in order" \
    $'${artifact_dir}/one.md\n${artifact_dir}/two.json' "$(manifest_index_get "$_O/a/manifest.yaml" outputs.path | sed '/^$/d')"
assert_eq "[SPEC-8] a manifest with no outputs block → nothing" "" "$(manifest_index_get "$_O/b/manifest.yaml" outputs.path)"
assert_eq "[SPEC-8] path: lines outside the outputs block are not outputs" \
    '${artifact_dir}/only.md' "$(manifest_index_get "$_O/c/manifest.yaml" outputs.path | sed '/^$/d')"
# review on #2175: the warm path (manifest_index_rows) emits the list key too,
# one row per value, exactly as the cold build does.
: > "$AWKS"; : > "$FINDS"
# (find's file order is not guaranteed across platforms — compare sorted.)
_warm="$(manifest_index_rows "$_O" | grep $'\034outputs.path\034' | sed 's/.*\x1c//' | LC_ALL=C sort | tr '\n' ' ')"
assert_eq "[SPEC-8] the warm rows path emits one row per output value (no fork)" \
    '${artifact_dir}/one.md ${artifact_dir}/only.md ${artifact_dir}/two.json ' "$_warm"
assert_eq "[SPEC-8] …and forks nothing" "0|0" "$(_n "$AWKS")|$(_n "$FINDS")"

# ─── SPEC-9: a symlinked plugin dir is indexed ───────────────────────────────
print_test_section "SPEC-9: a plugin dir linked in by a symlink is in the index"
_L="$TEST_TEMP_DIR/linked/plugins"; mkdir -p "$_L/persona" "$TEST_TEMP_DIR/real-persona/p9"
printf 'id: p9\nkind: persona\npersona:\n  role: tester\n' > "$TEST_TEMP_DIR/real-persona/p9/manifest.yaml"
zb_test_stage_of "$TEST_TEMP_DIR/real-persona/p9/manifest.yaml"
ln -s "$TEST_TEMP_DIR/real-persona/p9" "$_L/persona/p9"
yaml_cache_flush; manifest_index_load "$_L"
_v9="$(manifest_index_get "$_L/persona/p9/manifest.yaml" persona.role)"; _rc9=$?
assert_eq "[SPEC-9] the linked manifest is served from the index" "0|tester" "$_rc9|${_v9%$'\n'}"
yaml_cache_flush; yaml_cache_prewarm "$_L"; : > "$AWKS"
awk() { printf 'x\n' >> "$AWKS"; command awk "$@"; }
_k9="$(yaml_get "$_L/persona/p9/manifest.yaml" kind)"
unset -f awk
assert_eq "[SPEC-9] …and a prewarm covers it (no awk)" "0|persona" "$(_n "$AWKS")|${_k9%$'\n'}"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
