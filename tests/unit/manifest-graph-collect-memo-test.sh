#!/usr/bin/env bash
# tests/unit/manifest-graph-collect-memo-test.sh — manifest_graph_collect is
# memoised on (root, stage) (#2129). Every consumer of a stage's manifest —
# pre-iter cleanup, the summaries collector, the aggregator roster, feedback
# resolution — walked plugins/ again: ~36 `find` sweeps ≈ 1.3s per cycle
# iteration. A hit is validated against the manifest on disk (still present,
# still that id) so a fixture rewritten mid-test cannot serve a stale path;
# a miss is never memoised because fixtures are created after first lookup.
# The memo is a file under $ZBUILD_STATE_DIR because nearly every caller runs
# the lookup in a `$( )` capture, where a shell variable would die.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/manifest-graph.sh
source "$REPO_ROOT/scripts/lib/manifest-graph.sh"

print_test_header "manifest_graph_collect — memoised per (root, stage) (#2129)"
setup_test_env "manifest-graph-collect-memo"

# The callers that matter run the lookup inside `$( )`, so the memo has to
# survive a subshell: it lives under the run's state dir.
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"; mkdir -p "$ZBUILD_STATE_DIR"
PROOT="$TEST_TEMP_DIR/plugins"
mkdir -p "$PROOT/tool/mg-a" "$PROOT/tool/mg-b"
printf 'id: mg-a\nname: A\nkind: tool\nversion: 0.0.1\n' > "$PROOT/tool/mg-a/manifest.yaml"
zb_test_stage_of "$PROOT/tool/mg-a/manifest.yaml"
printf 'id: mg-b\nname: B\nkind: tool\nversion: 0.0.1\n' > "$PROOT/tool/mg-b/manifest.yaml"
zb_test_stage_of "$PROOT/tool/mg-b/manifest.yaml"

# Count tree walks: a shell function shadows the binary inside the process
# substitution the lookup uses; the counter is a file so a subshell can bump it.
WALKS="$TEST_TEMP_DIR/walks"; : > "$WALKS"
find() { printf 'x\n' >> "$WALKS"; command find "$@"; }
_walks() { wc -l < "$WALKS" | tr -d ' '; }

p1="$(manifest_graph_collect "$PROOT" mg-a)"
assert_eq "[SPEC-1] the first lookup resolves the manifest" "$PROOT/tool/mg-a/manifest.yaml" "$p1"
assert_eq "[SPEC-1] …with one walk" "1" "$(_walks)"
p2="$(manifest_graph_collect "$PROOT" mg-a)"
assert_eq "[SPEC-2] the second lookup returns the same path" "$p1" "$p2"
assert_eq "[SPEC-2] …without walking again" "1" "$(_walks)"
_pb="$(manifest_graph_collect "$PROOT" mg-b)"
assert_eq "[SPEC-2] a different stage walks once more" "2" "$(_walks)"
: > "$WALKS"
unset ZBUILD_STATE_DIR
_pn="$(manifest_graph_collect "$PROOT" mg-a)"; _pn="$(manifest_graph_collect "$PROOT" mg-a)"
assert_eq "[SPEC-2b] with no state dir a \$( ) caller cannot be served from memory (2 walks)" "2" "$(_walks)"
export ZBUILD_STATE_DIR="$TEST_TEMP_DIR/state"

# A miss is not memoised: the fixture may appear later.
manifest_graph_collect "$PROOT" mg-c >/dev/null 2>&1
mkdir -p "$PROOT/tool/mg-c"
printf 'id: mg-c\nname: C\nkind: tool\nversion: 0.0.1\n' > "$PROOT/tool/mg-c/manifest.yaml"
zb_test_stage_of "$PROOT/tool/mg-c/manifest.yaml"
p3="$(manifest_graph_collect "$PROOT" mg-c)"
assert_eq "[SPEC-3] a stage created after a miss is found" "$PROOT/tool/mg-c/manifest.yaml" "$p3"

# A hit whose manifest was rewritten to another id is not served stale.
printf 'id: mg-renamed\nname: A\nkind: tool\nversion: 0.0.1\n' > "$PROOT/tool/mg-a/manifest.yaml"
zb_test_stage_of "$PROOT/tool/mg-a/manifest.yaml"
set +e; p4="$(manifest_graph_collect "$PROOT" mg-a)"; rc4=$?; set -e
assert_eq "[SPEC-4] a memoised path whose id changed is not returned" "" "$p4"
assert_eq "[SPEC-4] …and the lookup reports the miss" "1" "$rc4"
rm -rf "$PROOT/tool/mg-b"
set +e; p5="$(manifest_graph_collect "$PROOT" mg-b)"; rc5=$?; set -e
assert_eq "[SPEC-4] a memoised path that was deleted is not returned" "" "$p5"

# A walk reads every manifest in ONE awk, however many there are (ADR-065 §5).
# A miss is a full walk: with one awk per manifest that was 45 awks a call,
# 13,148 across the ten slowest test files.
AWKS="$TEST_TEMP_DIR/awks"; : > "$AWKS"
awk() { printf 'x\n' >> "$AWKS"; command awk "$@"; }
for _i in 1 2 3 4 5 6; do
    mkdir -p "$PROOT/tool/mg-n$_i"
    printf 'id: mg-n%s\nname: N\nkind: tool\nversion: 0.0.1\n' "$_i" > "$PROOT/tool/mg-n$_i/manifest.yaml"
    zb_test_stage_of "$PROOT/tool/mg-n$_i/manifest.yaml"
done
: > "$AWKS"   # the fixtures' own awks are not the lookup's
set +e; _pm="$(manifest_graph_collect "$PROOT" mg-none)"; _rcm=$?; set -e
assert_eq "[SPEC-5] a stage no manifest names is a miss" "1" "$_rcm"
assert_eq "[SPEC-5] …found by reading all 8 manifests in one awk" "1" "$(wc -l < "$AWKS" | tr -d ' ')"
: > "$AWKS"
_pn6="$(manifest_graph_collect "$PROOT" mg-n6)"
assert_eq "[SPEC-5] a walk still returns the manifest whose id matches" "$PROOT/tool/mg-n6/manifest.yaml" "$_pn6"
assert_eq "[SPEC-5] …with one awk" "1" "$(wc -l < "$AWKS" | tr -d ' ')"

# A loop or map member is its stage file (ADR-054): found with no walk and no
# awk, and a name with no stage file is a miss.
mkdir -p "$PROOT/agent/mg-r3"
printf 'id: mg-r3\nkind: agent\n' > "$PROOT/agent/mg-r3/manifest.yaml"
zb_test_stage_of "$PROOT/agent/mg-r3/manifest.yaml" bound-member
: > "$AWKS"; : > "$WALKS"
_pr="$(manifest_graph_resolve_member "$PROOT" bound-member)"
assert_eq "[SPEC-6] a member resolves to its stage file" "$ZBUILD_STAGES_ROOT/bound-member.yaml" "$_pr"
assert_eq "[SPEC-6] …with no awk and no walk" "0|0" "$(wc -l < "$AWKS" | tr -d ' ')|$(_walks)"
set +e; _prn="$(manifest_graph_resolve_member "$PROOT" no-such-member)"; _rcrn=$?; set -e
assert_eq "[SPEC-6] a member with no stage file is a miss" "1|" "$_rcrn|$_prn"
unset -f awk

# The memo file's name is built by the shell, not by `printf | cksum` in a
# subshell on every lookup (ADR-065 §5).
_CK="$TEST_TEMP_DIR/cksums"; : > "$_CK"
cksum() { printf 'x\n' >> "$_CK"; command cksum "$@"; }
_pm1="$(manifest_graph_collect "$PROOT" mg-n6)"; _pm2="$(manifest_graph_collect "$PROOT" mg-n6)"
assert_eq "[SPEC-7] lookups name their memo file without cksum" "0|$PROOT/tool/mg-n6/manifest.yaml" "$(wc -l < "$_CK" | tr -d ' ')|$_pm2"
unset -f cksum
# Two roots whose names differ only by `/` vs `_` share a memo file name; a hit
# from the other root is not served.
mkdir -p "$TEST_TEMP_DIR/r_x/tool/mg-a" "$TEST_TEMP_DIR/r/x/tool/mg-a"
printf 'id: mg-a\n' > "$TEST_TEMP_DIR/r_x/tool/mg-a/manifest.yaml"
zb_test_stage_of "$TEST_TEMP_DIR/r_x/tool/mg-a/manifest.yaml"
printf 'id: mg-a\n' > "$TEST_TEMP_DIR/r/x/tool/mg-a/manifest.yaml"
zb_test_stage_of "$TEST_TEMP_DIR/r/x/tool/mg-a/manifest.yaml"
_q1="$(manifest_graph_collect "$TEST_TEMP_DIR/r_x" mg-a)"; _q2="$(manifest_graph_collect "$TEST_TEMP_DIR/r/x" mg-a)"
assert_eq "[SPEC-7] each root gets its own manifest even when the memo names collide" \
    "$TEST_TEMP_DIR/r_x/tool/mg-a/manifest.yaml|$TEST_TEMP_DIR/r/x/tool/mg-a/manifest.yaml" "$_q1|$_q2"

unset -f find
cleanup_test_env
print_test_results
exit $((FAIL > 0))
