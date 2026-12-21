#!/usr/bin/env bash
# Integration: self-host contract-lib redirect (#963). A working-tree-only
# acceptance-grammar extension is honored by the acceptance-gate in the SAME run
# via ZBUILD_CONTRACT_LIB_DIR. Subprocess-boundary: the gate runs in a clean
# `bash -c` child so the override env crosses the process boundary like a real run.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/repo-tests-fixture.sh
source "$REPO_ROOT/tests/lib/repo-tests-fixture.sh"

print_test_header "self-host contract-lib redirect (#963)"
setup_test_env "self-host-contract-redirect"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
GIT="$(command -v git)"

# ── Working-tree grammar: the run's tree, with the real grammar libs copied as
# the production snapshot copies them (_runner_snapshot_contract_libs, #1752:
# every top-level lib; a hand-picked list once left out env-scrub.sh), and
# design's reader EXTENDED to read a NEW part type, spec2, as a SPEC, which the
# installed reader does not. Design's reader is design's own (decided with the
# user 2026-12-07): when self-grading, it is read from the run's tree
# (ZBUILD_REPO_ROOT), as the snapshot's libs are.
OVERRIDE_TREE="$TEST_TEMP_DIR/wt"
OVERRIDE_LIB="$TEST_TEMP_DIR/wt-lib"
mkdir -p "$OVERRIDE_LIB" "$OVERRIDE_TREE/scripts/lib" "$OVERRIDE_TREE/plugins/agent/design/lib"
cp "$REPO_ROOT"/scripts/lib/*.sh "$OVERRIDE_LIB/"
cp "$REPO_ROOT"/scripts/lib/*.sh "$OVERRIDE_TREE/scripts/lib/"
mkdir -p "$OVERRIDE_LIB/records" "$OVERRIDE_TREE/config/records"   # the kinds' definitions, as the snapshot and a tree hold them
cp "$REPO_ROOT"/config/records/*.json "$OVERRIDE_LIB/records/"; cp "$REPO_ROOT"/config/records/*.json "$OVERRIDE_TREE/config/records/"
cp "$REPO_ROOT"/plugins/agent/design/lib/reader*.sh "$OVERRIDE_TREE/plugins/agent/design/lib/"
# Grammar extension: a part of type spec2 is a SPEC too.
_rd="$OVERRIDE_TREE/plugins/agent/design/lib/reader.sh"
_lib="$(cat "$_rd")"
printf '%s\n' "${_lib//'if $f.type == "spec" then'/'if ($f.type == "spec" or $f.type == "spec2") then'}" > "$_rd"
# Guard: the edit actually changed the file (else the test would silently be inert).
if ! grep -q "spec2" "$_rd"; then
    echo "FATAL: grammar-extension edit did not patch design's reader" >&2
    exit 2
fi

# repo whose `main` lacks impl and whose feature HEAD adds impl + load-bearing test
_build_repo() {
    local repo; repo="$(setup_git_temp_repo "$1")"
    zb_fixture_repo_tests "$repo"   # its test commands (ADR-078 §5)
    (
        cd "$repo"
        "$GIT" checkout -q -b feature
        mkdir -p tests
        printf '#!/usr/bin/env bash\nmy_feature() { return 0; }\n' > impl.sh
        printf '%s\n' '#!/usr/bin/env bash
# [DSFEAT-1] feature is implemented
impl="$(cd "$(dirname "$0")/.." && pwd)/impl.sh"
[[ -f "$impl" ]] || exit 1
source "$impl"; my_feature' > tests/feature-test.sh
        chmod +x impl.sh tests/feature-test.sh
        "$GIT" add -A; "$GIT" commit -q -m feat
    )
    printf '%s' "$repo"
}

# Design's records, its one SPEC of the NEW type, by the records library's own
# writer (design's take knows no spec2, as the installed grammar does not).
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
# The change that adds spec2 declares it in design's manifest too, as the
# record library requires of every type it writes (audit F16): in its stage file.
awk '{ print } /^      spec:$/ { s = 1 } s && /^        fields:/ { print "      spec2:"; print "        description: \"a SPEC of the new type\""; print "        raise_when: \"as a spec\""; print; s = 0 }' \
    "$REPO_ROOT/config/stages/design.yaml" > "$TEST_TEMP_DIR/design-stage.yaml"
zb_test_stage_file design "$TEST_TEMP_DIR/design-stage.yaml"
# Only the write reads it: the gate finds design's reader in the run's tree.
_DSR="$ZBUILD_STAGES_ROOT"; unset ZBUILD_STAGES_ROOT
_write_design() {
    local _i=""; mkdir -p "$1/design-out"
    ZBUILD_STAGES_ROOT="$_DSR" ZBUILD_RUN_ID=redirect ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$1/design-out/design-output.json" design design-part DSFEAT "feature is implemented" \
        '{"type": "spec2", "tag": "code", "requirements": ["RQFEAT-1"], "parts": ["When: the feature runs", "Then: it is implemented"]}'
}

# Run the gate in a clean subprocess with an optional ZBUILD_CONTRACT_LIB_DIR.
# An empty override string falls back to the installed grammar (`:-` default).
_run_gate() {  # _run_gate <repo> <override_lib_or_empty> → sets RC, RESULT
    local repo="$1" override="$2"
    local state_dir="$repo/.zbuild-state"
    rm -rf "$state_dir"; mkdir -p "$state_dir/artifacts"
    cp "$repo/design-out/design-output.json" "$state_dir/artifacts/design-output.json"
    local ev_dir="$state_dir/events"; mkdir -p "$ev_dir"
    RC=0
    env _ZBUILD_ACCEPTANCE_GATE_LOADED= \
        ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" \
        ZBUILD_EVENTS_DIR="$ev_dir" \
        ZBUILD_EVENTS_JSONL="$ev_dir/events.jsonl" \
        ZBUILD_CONTRACT_LIB_DIR="$override" \
        ZBUILD_REPO_ROOT="${override:+$OVERRIDE_TREE}" \
        bash -c '
            cd "$1" || exit 99
            source "$2/plugins/tool/test/plugin.sh"
            acceptance_gate_run "acceptance-gate" "$3/pipeline-state.json"
        ' _ "$repo" "$REPO_ROOT" "$state_dir" || RC=$?
    RESULT="$(cat "$state_dir/artifacts/acceptance-gate-result.json" 2>/dev/null || echo '{}')"
}

# ── WITH override: the working-tree grammar extension is honored → gate passes ─
print_test_section "1. override honors working-tree grammar extension"
REPO_W="$(_build_repo wt-redirect)"
_write_design "$REPO_W"
set +e; _run_gate "$REPO_W" "$OVERRIDE_LIB"; set -e
assert_eq "[SPEC-3] gate parses the new fence via override → rc=0" "0" "$RC"   # #2678: the new part type
assert_eq "[SPEC-3] gate outcome=pass with working-tree grammar" \
    "pass" "$(jq -r .outcome <<<"$RESULT")"

# ── CONTROL without override: the new fence is NOT recognized → malformed fail ─
print_test_section "2. control — without override the new fence is unrecognized"
REPO_C="$(_build_repo wt-control)"
_write_design "$REPO_C"
set +e; _run_gate "$REPO_C" ""; set -e
assert_eq "[SPEC-3] control: installed grammar rejects the new fence → rc=1" "1" "$RC"
assert_eq "[SPEC-3] control: outcome=fail (malformed, fence unrecognized)" \
    "fail" "$(jq -r .outcome <<<"$RESULT")"
assert_contains "[SPEC-3] control: failure is malformed_acceptance_block" \
    "$(jq -r '.failures[]?, .reason // empty' <<<"$RESULT")" "malformed_acceptance_block"

cleanup_test_env
print_test_results
