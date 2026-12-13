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
# OF6 [change] a stage's v2 result is of the standard type result.json@2, and
#             only its primary output is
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
# The test stages it writes as, declared as a manifest declares a stage (audit F6).
zb_test_record_stages out:OU:finding
LINT="$REPO_ROOT/scripts/lib/lint-output-types.sh"

# A repository: the engine's standard types, the list, one plugin and the
# stage that runs it, whose outputs are in its stage file (ADR-078 §1).
G="$TEST_TEMP_DIR/repo"; mkdir -p "$G/config/stages" "$G/plugins/tool/maker"
cp "$REPO_ROOT/config/output-types.json" "$G/config/"
printf '# types not yet moved\nold-thing.json@1\n' > "$G/config/output-types-legacy.txt"
printf 'id: maker\nkind: tool\n' > "$G/config/stages/maker.yaml"
cat > "$G/config/stages/maker.yaml" <<'EOF'
id: maker
runs: maker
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
printf '  - id: maker_new\n    path: "${artifact_dir}/new.json"\n    type: new-thing.json@1\n' >> "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF1] a type neither standard nor listed fails" "1" "$_rc"
assert_contains "[OF1] ...named" "$_o" "config/stages/maker.yaml: maker_new is of type new-thing.json@1, not a standard type"
git -C "$G" checkout -q -- config/stages
sed -i.bak 's/type: old-thing.json@1/type: records.json@2/' "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF2] a list entry nothing declares fails" "1" "$_rc"
assert_contains "[OF2] ...named" "$_o" "old-thing.json@1 is declared by no output: remove it"
git -C "$G" checkout -q -- config/stages
printf '  - id: maker_new\n    path: "${artifact_dir}/new.json"\n    type: new-thing.json@1\n' >> "$G/config/stages/maker.yaml"
printf 'new-thing.json@1\n' >> "$G/config/output-types-legacy.txt"; _lint
assert_eq "[OF3] an entry the branch adds fails" "1" "$_rc"
assert_contains "[OF3] ...named" "$_o" "new-thing.json@1 was added: the list only shrinks"

git -C "$G" checkout -q -- config
printf '  - id: maker_untyped\n    path: "${artifact_dir}/u.json"\n' >> "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF1] an output with no type fails" "1" "$_rc"
assert_contains "[OF1] ...named" "$_o" "maker_untyped declares no type"
git -C "$G" checkout -q -- config/stages
printf '# a note at the margin\n  - type: new-thing.json@1\n    id: maker_late\n    path: "${artifact_dir}/late.json"\n' >> "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF1] ...a type past a comment, written on the dash line, is read" "1" "$_rc"
assert_contains "[OF1] ...and named" "$_o" "new-thing.json@1, not a standard type"
git -C "$G" checkout -q -- config/stages
printf '  - id: maker_result\n    path: "${artifact_dir}/maker-result.json"\n    type: result.json@2\n    primary: true\n' >> "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF6] a stage's v2 result is of the standard type result.json@2" "0" "$_rc"
git -C "$G" checkout -q -- config/stages
printf '  - id: maker_other\n    path: "${artifact_dir}/other.json"\n    type: result.json@2\n' >> "$G/config/stages/maker.yaml"; _lint
assert_eq "[OF6] ...an output of it that is not the stage's primary fails" "1" "$_rc"
assert_contains "[OF6] ...named" "$_o" "maker_other is of type result.json@2 but is not the stage's primary output"
git -C "$G" checkout -q -- config/stages
_nb="$TEST_TEMP_DIR/nobase"; mkdir -p "$_nb"; cp -R "$G/config" "$G/plugins" "$_nb/"
_o="$(bash "$LINT" "$_nb" 2>&1)"
assert_contains "[OF3] with no starting commit, the lint says the list's growth was not checked" "$_o" "no commit the branch started from"

assert_contains "[OF3] npm run lint runs the lint" "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "lint-output-types.sh"
assert_contains "[OF3] ...and so does the CI lint job" "$(cat "$REPO_ROOT/.github/workflows/test.yml")" "bash scripts/lib/lint-output-types.sh"

print_test_section "OF4–OF5: after a stage"
P="$TEST_TEMP_DIR/plugins/tool/out"; mkdir -p "$P"
S="$TEST_TEMP_DIR/state"; A="$S/artifacts"; mkdir -p "$A" "$S/runtime"
cat > "$P/manifest.yaml" <<'EOF'
id: out
kind: tool
id_prefix: OU
records:
  creates: [finding]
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
zb_test_stage_of "$P/manifest.yaml"
_good() {
    rm -f "$A/out-records.json"
    ZBUILD_RUN_ID=of ZBUILD_STAGE_TRY=1 zb_rec_new_v _i "$A/out-records.json" out finding OUTONE "a finding" '{}' >/dev/null 2>&1
    printf 'https://github.com/o/r/pull/12\n' > "$A/pr-url.txt"
    printf '{"data":{"deployed":false}}\n' > "$A/deploy-result.json"
    rm -f "$S/runtime/artifact-contract-violated"
}
_of_scan() { _so="$(ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" scan_plugin_outputs "$P" "$S/pipeline-state.json" out 2>&1)"; _src=$?; }
# A records file is checked by the guard after every try (audit C3); the rest by the scan.
_of_guard() { _so="$(ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev.jsonl" zb_records_guard "$P" "$S/pipeline-state.json" out 2>&1)"; _src=$?; }
_good; _of_scan
assert_eq "[OF5] outputs that meet their standards pass" "0" "$_src"
_good; printf '{"records": "not a list"}\n' > "$A/out-records.json"; _of_guard
# Audit C3 (F32): a records file not in the standard is put back (tests/integration/
# records-saved-copy-test.sh) and the try made unusable — never the broken marker.
assert_eq "[OF4] a records file not in the record standard fails, the try marked unusable, not broken" "1|yes|no" \
    "$_src|$([[ -f "$S/runtime/records-put-back.out" ]] && echo yes)|$([[ -f "$S/runtime/artifact-contract-violated" ]] && echo yes || echo no)"
assert_contains "[OF4] ...named, not in the standard format" "$_so" "out-records.json is not in the standard format (records.json@2)"
_good; printf 'see https://github.com/o/r/pull/12\n' > "$A/pr-url.txt"; _of_scan
assert_eq "[OF4] a pull request address that is not one fails" "1" "$_src"
assert_contains "[OF4] ...named" "$_so" "pr-url.txt is not in the standard format (pr-url.txt@1)"
_good; printf '{"data":{"deployed":"yes"}}\n' > "$A/deploy-result.json"; _of_scan
assert_eq "[OF4] a deploy result with no deployed true/false fails" "1" "$_src"
assert_contains "[OF4] ...named" "$_so" "deploy-result.json is not in the standard format (deploy-result.json@1)"

_good; cp "$A/out-records.json" "$TEST_TEMP_DIR/real-records.json"; rm -f "$A/out-records.json"; ln -s "$TEST_TEMP_DIR/real-records.json" "$A/out-records.json"; _of_guard
assert_eq "[OF4] a records file that is a link fails (a records file is a plain file)" "1" "$_src"
_good; : > "$A/deploy-result.json"; sed -i.bak 's/    required: true/    required: false/' "$P/manifest.yaml"; zb_test_stage_of "$P/manifest.yaml"; _of_scan
assert_eq "[OF4] a present output of a standard type that is empty fails, optional too" "1" "$_src"
cp "$P/manifest.yaml.bak" "$P/manifest.yaml"
zb_test_stage_of "$P/manifest.yaml"
_good; printf 'https://github.com/o/r/pull/12\0and more\n' > "$A/pr-url.txt"; _of_scan
assert_eq "[OF4] a pull request address with a NUL and more after it fails" "1" "$_src"
_good; sed -i.bak 's|    path: "${artifact_dir}/out-records.json"|    path: '"'"'${artifact_dir}/out-records.json'"'"'|' "$P/manifest.yaml"; zb_test_stage_of "$P/manifest.yaml"
printf '{"records": "not a list"}\n' > "$A/out-records.json"; _of_guard
assert_eq "[OF4] a single-quoted path is read as the presence check reads it" "1" "$_src"
cp "$P/manifest.yaml.bak" "$P/manifest.yaml"
zb_test_stage_of "$P/manifest.yaml"
_good; _so="$(ZBUILD_RECORD_RULES="$TEST_TEMP_DIR/no-rules" bash -c 'source "$1/core/plugin-registry/registry.sh" >/dev/null 2>&1; ZBUILD_EVENTS_JSONL="$4/ev2.jsonl" scan_plugin_outputs "$2" "$3/pipeline-state.json" out' _ "$REPO_ROOT" "$P" "$S" "$TEST_TEMP_DIR" 2>&1)"; _src=$?
assert_eq "[OF4] the check that cannot run fails closed" "1" "$_src"
assert_contains "[OF4] ...saying why" "$_so" "the standard-format check could not run"
assert_eq "[OF4] ...naming only the outputs it could not check" "0" "$(grep -c 'is not in the standard format ()' <<< "$_so" || true)"

print_test_section "OF4: through a dispatch, with its event, reason and finding"
cat > "$P/plugin.sh" <<'EOF'
out_run() {
    local a="${ZBUILD_STATE_DIR:?}/artifacts"
    printf '{"records": "not a list"}\n' > "$a/out-records.json"
    printf 'https://github.com/o/r/pull/12\n' > "$a/pr-url.txt"
    printf '{"data":{"deployed":false}}\n' > "$a/deploy-result.json"
}
EOF
printf 'hooks:\n  run: out_run\n' >> "$P/manifest.yaml"
zb_test_stage_of "$P/manifest.yaml"
rm -f "$S/runtime/artifact-contract-violated"; : > "$TEST_TEMP_DIR/ev3.jsonl"
ZBUILD_STATE_DIR="$S" ZBUILD_CURRENT_STAGE=out ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/ev3.jsonl" \
    plugin_hook_call "$P" run out "$S/pipeline-state.json" >/dev/null 2>&1; _dr=$?
assert_eq "[OF4] a dispatch whose records output is not standard fails, marked unusable (audit C3)" "1|yes" "$(( _dr != 0 ))|$([[ -f "$S/runtime/records-put-back.out" ]] && echo yes)"
assert_contains "[OF4] ...with plugin.artifact.malformed" "$(cat "$TEST_TEMP_DIR/ev3.jsonl")" '"plugin.artifact.malformed"'
assert_contains "[OF4] ...and plugin.records.put_back, saying how" "$(jq -r 'select(.type=="plugin.records.put_back") | .data.how' "$TEST_TEMP_DIR/ev3.jsonl" 2>/dev/null)" "moved aside"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
