#!/usr/bin/env bash
# tests/unit/output-format-test.sh — every output a stage hands on is in the
# engine's standard format (decided with the user 2026-12-07; ADR-077 amendment):
# each stage's details may differ, the overall format may not. The check asks
# only "is this the standard format?", never looks for a stage's old forms.
#
# OF1 [change] an output whose declared type is neither one of the engine's
#             standard types (config/output-types.json) nor on the list of
#             types not yet moved (config/output-types-legacy.txt) fails the
#             lint, named
# OF2 [change] a list entry no manifest declares fails (the list only shrinks)
# OF3 [change] an entry the branch adds to the list fails
# OF4 [change] after a stage, an output of a standard type that does not meet
#             its standard fails the dispatch's output check, named and marked
#             like a missing output: a records file not in the record standard,
#             a pull request address that is not one, a deploy result with no
#             deployed true/false
# OF5 [change] ...and outputs that meet it pass (a records file made with the
#             record library's own writer)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/plugin-registry/registry.sh
source "$REPO_ROOT/core/plugin-registry/registry.sh" >/dev/null 2>&1
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
print_test_header "every output in the engine's standard format (#2678)"
setup_test_env "output-format"
LINT="$REPO_ROOT/scripts/lib/lint-output-types.sh"

# A repository: the engine's standard types, the list, one plugin.
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/config" "$G/plugins/tool/maker"
cp "$REPO_ROOT/config/output-types.json" "$G/config/"
printf '# types not yet moved\nold-thing.json@1\n' > "$G/config/output-types-legacy.txt"
cat > "$G/plugins/tool/maker/manifest.yaml" <<'EOF'
id: maker
outputs:
  - id: maker_records
    path: "${artifact_dir}/maker-records.json"
    type: records.json@2
  - id: maker_old
    path: "${artifact_dir}/old.json"
    type: old-thing.json@1
EOF
git -C "$G" init -q -b main && git -C "$G" -c user.email=t@t -c user.name=t add -A && git -C "$G" -c user.email=t@t -c user.name=t commit -qm base
git -C "$G" checkout -qb work
_lint() { _o="$(bash "$LINT" "$G" 2>&1)"; _rc=$?; }

print_test_section "OF1–OF3: the lint"
_lint
assert_eq "[OF1] a standard type and a listed one pass" "0" "$_rc"
printf '  - id: maker_new\n    path: "${artifact_dir}/new.json"\n    type: new-thing.json@1\n' >> "$G/plugins/tool/maker/manifest.yaml"; _lint
assert_eq "[OF1] a type neither standard nor listed fails" "1" "$_rc"
assert_contains "[OF1] ...named" "$_o" "plugins/tool/maker/manifest.yaml: maker_new is of type new-thing.json@1, not a standard type"
git -C "$G" checkout -q -- plugins
sed -i.bak 's/type: old-thing.json@1/type: records.json@2/' "$G/plugins/tool/maker/manifest.yaml"; _lint
assert_eq "[OF2] a list entry nothing declares fails" "1" "$_rc"
assert_contains "[OF2] ...named" "$_o" "old-thing.json@1 is declared by no output: remove it"
git -C "$G" checkout -q -- plugins
printf '  - id: maker_new\n    path: "${artifact_dir}/new.json"\n    type: new-thing.json@1\n' >> "$G/plugins/tool/maker/manifest.yaml"
printf 'new-thing.json@1\n' >> "$G/config/output-types-legacy.txt"; _lint
assert_eq "[OF3] an entry the branch adds fails" "1" "$_rc"
assert_contains "[OF3] ...named" "$_o" "new-thing.json@1 was added: the list only shrinks"

print_test_section "OF4–OF5: after a stage"
P="$TEST_TEMP_DIR/plugins/tool/out"; mkdir -p "$P"
S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A" "$S/runtime"
cat > "$P/manifest.yaml" <<'EOF'
id: out
kind: tool
outputs:
  - id: out_records
    path: "${artifact_dir}/out-records.json"
    type: records.json@2
    required: true
  - id: out_pr
    path: "${artifact_dir}/pr-url.txt"
    type: pr-url.txt@1
    required: true
  - id: out_deploy
    path: "${artifact_dir}/deploy-result.json"
    type: deploy-result.json@1
    required: true
EOF
_good() {
    rm -f "$A/out-records.json"
    ZBUILD_RUN_ID=of ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$A/out-records.json" out finding OUTONE "a finding" '{"type": "own-check"}' >/dev/null 2>&1
    printf 'https://github.com/o/r/pull/12\n' > "$A/pr-url.txt"
    printf '{"data":{"deployed":false}}\n' > "$A/deploy-result.json"
    rm -f "$S/runtime/artifact-contract-violated"
}
_of_scan() { _so="$(ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" scan_plugin_outputs "$P" "$S/pipeline-state.json" out 2>&1)"; _src=$?; }
_good; _of_scan
assert_eq "[OF5] outputs that meet their standards pass" "0" "$_src"
_good; printf '{"records": "not a list"}\n' > "$A/out-records.json"; _of_scan
assert_eq "[OF4] a records file not in the record standard fails" "1|yes" "$_src|$([[ -f "$S/runtime/artifact-contract-violated" ]] && echo yes)"
assert_contains "[OF4] ...named, not in the standard format" "$_so" "out-records.json is not in the standard format (records.json@2)"
_good; printf 'see https://github.com/o/r/pull/12\n' > "$A/pr-url.txt"; _of_scan
assert_eq "[OF4] a pull request address that is not one fails" "1" "$_src"
assert_contains "[OF4] ...named" "$_so" "pr-url.txt is not in the standard format (pr-url.txt@1)"
_good; printf '{"data":{"deployed":"yes"}}\n' > "$A/deploy-result.json"; _of_scan
assert_eq "[OF4] a deploy result with no deployed true/false fails" "1" "$_src"
assert_contains "[OF4] ...named" "$_so" "deploy-result.json is not in the standard format (deploy-result.json@1)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
