#!/usr/bin/env bash
# Tests: ADR-069 (#1136) — the secret scan (C26: test folders left out, #2830); #2371 moved it from the secret-scan
# stage into build (plugins/agent/build/lib/secrets.sh), which scans its own change.
# Verifies the merge-base..HEAD diff scan: a planted fixture secret → fail (with
# the offending path), a clean diff → pass, an empty diff → skip, and an
# allowlisted fixture → pass. Every secret fixture is ASSEMBLED FROM FRAGMENTS at
# runtime so no matchable pattern ever appears literally in THIS source file —
# that keeps the gate from flagging its own test on this very PR.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../plugins/agent/build/plugin.sh
source "$REPO_ROOT/plugins/agent/build/plugin.sh"
# Test-author's commits are made by test-author's own code: build reads the
# mark that code writes.
# shellcheck source=../../plugins/agent/test-author/plugin.sh
source "$REPO_ROOT/plugins/agent/test-author/plugin.sh"

print_test_header "build's secret scan — diff secret detection (#1136, #2371)"
setup_test_env "secret-scan"

GIT="$(command -v git)"

# Fragments → fixtures (kept out of this file as contiguous literals).
AWS_KEY="AKIA""IOSFODNN7EXAMPLE"                       # AKIA + 16 = AWS doc example
CRED_VAL="aabbccddeeff112233"                          # 18-char quoted value
PEM_HDR="$(printf -- '-----%s RSA %s-----' 'BEGIN' 'PRIVATE KEY')"

# run_scan <repo> [allowlist_file] → echoes the scan as JSON: the outcome (fail
# when a secret was found) and the locations, as build's check reports them.
run_scan() {
    local repo="$1" allow="${2:-}" loc
    ZBUILD_SECRET_SCAN_ALLOWLIST_FILE="$allow" _build_secret_check "$repo" >/dev/null 2>&1 || true
    { for loc in "${_BUILD_SECRET_LOCATIONS[@]}"; do printf '%s\n' "$loc"; done; } \
        | jq -R 'select(length>0) | split("\t") | {file:.[0], line:(.[1]|tonumber), rule:.[2]}' \
        | jq -sc '{outcome: (if length > 0 then "fail" else "pass" end), data: {finding_count: length, locations: .}}'
}

# ── Case 1: planted AWS key on a feature branch → fail (with path) ────────────
REPO1="$(setup_git_temp_repo ss-repo1)"
(
    cd "$REPO1"
    "$GIT" checkout -q -b feature
    mkdir -p src
    printf 'aws_access_key_id = "%s"\n' "$AWS_KEY" > src/config.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: add config"
)
OUT1="$(run_scan "$REPO1")"
assert_json_key "C1: AWS key → outcome=fail" "$OUT1" '.outcome' "fail"
assert_json_key "C1: finding rule is aws_access_key_id" "$OUT1" '.data.locations[0].rule' "aws_access_key_id"
assert_json_key "C1: offending path reported" "$OUT1" '.data.locations[0].file' "src/config.sh"

# ── Case 2: quoted credential assignment → fail ──────────────────────────────
REPO2="$(setup_git_temp_repo ss-repo2)"
(
    cd "$REPO2"
    "$GIT" checkout -q -b feature
    printf 'api_key = "%s"\n' "$CRED_VAL" > creds.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: creds"
)
OUT2="$(run_scan "$REPO2")"
assert_json_key "C2: credential assignment → outcome=fail" "$OUT2" '.outcome' "fail"
assert_json_key "C2: rule is credential_assignment" "$OUT2" '.data.locations[0].rule' "credential_assignment"

# ── Case 26: the test folders are test-author's, not build's ────────────────
# Build may not change a file in the test folders (its change there is put
# back), so a secret there is not build's to remove: test-author's own check
# finds it (ADR-069 §4, §5). #1602 run 51497239104: 15 lines in test-author's
# files ended both of build's tries.
REPO26="$(setup_git_temp_repo ss-repo26)"
(
    cd "$REPO26"
    "$GIT" checkout -q -b feature
    mkdir -p tests plugins/agent/x/tests
    printf 'api_key = "%s"\n' "$CRED_VAL" > tests/a-test.sh
    printf 'api_key = "%s"\n' "$CRED_VAL" > plugins/agent/x/tests/b-test.sh
    _ta_commit_testfiles "" "$PWD" "test-author: tests" >/dev/null
    printf 'api_key = "%s"\n' "$CRED_VAL" > creds.sh
    "$GIT" add -A; "$GIT" commit -q -m "build: creds" -m "Zbuild-Stage: build"
)
OUT26="$(run_scan "$REPO26")"
assert_eq "C26: a secret in a test-folder file is not build's finding; one outside is" \
    "creds.sh" "$(jq -r '[.data.locations[].file] | join(" ")' <<< "$OUT26")"

# A test-folder file whose name git quotes is still in the test folders.
REPO29="$(setup_git_temp_repo ss-repo29)"
(
    cd "$REPO29"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf 'api_key = "%s"\n' "$CRED_VAL" > "tests/caf$(printf '\303\251')-test.sh"
    printf 'api_key = "%s"\n' "$CRED_VAL" > 'tests/a"b-test.sh'
    _ta_commit_testfiles "" "$PWD" "test-author: tests" >/dev/null
)
OUT29="$(run_scan "$REPO29")"
assert_json_key "C29: a test-folder file whose name git quotes (non-ASCII, a quote mark) is left out too" "$OUT29" '.outcome' "pass"

# The file of the scan's first finding, or nothing.
_first_file() { local l="${_BUILD_SECRET_LOCATIONS[0]:-}"; printf '%s' "${l%%$'\t'*}"; }
# A test-folder file build itself committed this round (its put-back reads only
# what is not committed) is build's: the scan keeps it.
REPO28="$(setup_git_temp_repo ss-repo28)"
(
    cd "$REPO28"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf 'api_key = "%s"\n' "$CRED_VAL" > tests/a-test.sh
    _ta_commit_testfiles "" "$PWD" "test-author: tests" >/dev/null
)
_r28="$("$GIT" -C "$REPO28" rev-parse HEAD)"
( cd "$REPO28"; printf 'api_key = "%s"\n' "$CRED_VAL" > tests/b-test.sh; "$GIT" add -A; "$GIT" commit -q -m "build: commits a test" )
_BUILD_ROUND_BASE="$_r28" _build_secret_check "$REPO28" >/dev/null 2>&1 || true
assert_eq "C28: a test-folder file build committed this round is build's finding; test-author's is not" \
    "1|tests/b-test.sh" "${#_BUILD_SECRET_LOCATIONS[@]}|$(_first_file)"
# ... and in every round after: a test-folder file a commit not test-author's
# touched stays build's, whenever it was committed.
_BUILD_ROUND_BASE="$("$GIT" -C "$REPO28" rev-parse HEAD)" _build_secret_check "$REPO28" >/dev/null 2>&1 || true
assert_eq "C32: a test-folder file build committed in an earlier round is still build's finding" \
    "1|tests/b-test.sh" "${#_BUILD_SECRET_LOCATIONS[@]}|$(_first_file)"

# With no merge base (a shallow clone), test-author cannot tell which lines its
# branch added, so it scans none: build's scan, from the run's start commit,
# then keeps the test folders.
REPO27="$(setup_git_temp_repo ss-repo27)"
(
    cd "$REPO27"
    "$GIT" checkout -q -b feature
    mkdir -p tests
    printf 'api_key = "%s"\n' "$CRED_VAL" > tests/a-test.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: tests"
    "$GIT" branch -q -D main
)
ZBUILD_RUN_START_COMMIT="$("$GIT" -C "$REPO27" rev-parse HEAD~1)" _build_secret_check "$REPO27" >/dev/null 2>&1 || true
assert_eq "C27: with no merge base, a secret in a test-folder file is still build's finding" \
    "1|tests/a-test.sh" "${#_BUILD_SECRET_LOCATIONS[@]}|$(_first_file)"

# ── Case 3: clean diff → pass ────────────────────────────────────────────────
REPO3="$(setup_git_temp_repo ss-repo3)"
(
    cd "$REPO3"
    "$GIT" checkout -q -b feature
    printf 'greeting="hello world"\nexport COUNT=3\n' > app.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: app"
)
OUT3="$(run_scan "$REPO3")"
assert_json_key "C3: clean diff → outcome=pass" "$OUT3" '.outcome' "pass"
assert_json_key "C3: clean diff → 0 findings" "$OUT3" '.data.finding_count' "0"

# ── Case 4: empty diff (HEAD == merge-base on main) → skip ────────────────────
REPO4="$(setup_git_temp_repo ss-repo4)"
OUT4="$(run_scan "$REPO4")"
assert_json_key "C4: empty diff → outcome=pass (nothing to scan, #2366)" "$OUT4" '.outcome' "pass"

# ── Case 18/19: a change the scan could not read is never clean ────────────────
# scan_outcome <repo> → the scan's own outcome: empty when it ran, else why not.
scan_outcome() { ZBUILD_RUN_START_COMMIT="${START:-}" _build_secret_check "$1" >/dev/null 2>&1 || true; printf '%s' "${_BUILD_SECRET_OUTCOME:-ran}"; }
# scan_found <repo> → "<outcome> <rules found>", the scan run as build runs it.
scan_found() {
    local loc r=""
    ZBUILD_RUN_START_COMMIT="${START:-}" _build_secret_check "$1" >/dev/null 2>&1 || true
    for loc in "${_BUILD_SECRET_LOCATIONS[@]}"; do r+=" ${loc##*$'\t'}"; done
    printf '%s%s' "${_BUILD_SECRET_OUTCOME:-ran}" "$r"
}
REPO7="$(setup_git_temp_repo ss-repo7)"
(
    cd "$REPO7"
    "$GIT" checkout -q --orphan unrelated
    printf 'aws_access_key_id = "%s"\n' "$AWS_KEY" > leak.sh
    "$GIT" add -A; "$GIT" commit -q -m "no history in common with main"
)
assert_eq "C18: no base commit to diff from → broken, not clean" "broken" "$(scan_outcome "$REPO7")"
ZBUILD_RUN_START_COMMIT="" _build_secret_check "$REPO7" >/dev/null 2>&1 || true
assert_contains "C18: ...saying no base commit was found" "${_BUILD_SECRET_WHY:-}" "no base commit"

REPO8="$(setup_git_temp_repo ss-repo8)"
(
    cd "$REPO8"
    "$GIT" checkout -q -b feature
    printf 'aws_access_key_id = "%s"\n' "$AWS_KEY" > leak.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: leak"
    _blob="$("$GIT" rev-parse HEAD:leak.sh)"
    mv ".git/objects/${_blob:0:2}/${_blob:2}" "$TEST_TEMP_DIR/lost-blob"
)
assert_eq "C19: a diff git cannot produce → broken, not clean" "broken" "$(scan_outcome "$REPO8")"
ZBUILD_RUN_START_COMMIT="" _build_secret_check "$REPO8" >/dev/null 2>&1 || true
assert_contains "C19: ...saying git could not produce the diff, with git's words" "${_BUILD_SECRET_WHY:-}" "git diff"
assert_eq "C19: (guard) an empty diff git produced still ran" "ran" "$(scan_outcome "$REPO4")"

# ── Case 20: no trunk found, the run's start commit is the base ──────────────
REPO20="$(setup_git_temp_repo ss-repo20)"
(
    cd "$REPO20"
    "$GIT" branch -q -m dev
    "$GIT" checkout -q -b feature
    printf 'aws_access_key_id = "%s"\n' "$AWS_KEY" > leak.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: leak"
)
START="$("$GIT" -C "$REPO20" rev-parse dev)"
assert_eq "C20: no trunk, but the run's start commit: scanned from it, the key found" "ran aws_access_key_id" "$(scan_found "$REPO20")"
START=""
assert_eq "C20: (guard) no trunk and no start commit: broken" "broken" "$(scan_outcome "$REPO20")"

# ── Case 21–24: the diff is read as plain text, whatever git is told ─────────
_leak_repo() {   # _leak_repo <name> <file> <content> → a feature branch adding it
    local r; r="$(setup_git_temp_repo "$1")"
    ( cd "$r" && "$GIT" checkout -q -b feature && printf '%b' "$3" > "$2" && "$GIT" add -A && "$GIT" commit -q -m leak )
    printf '%s' "$r"
}
REPO21="$(_leak_repo ss-repo21 leak.sh "aws_access_key_id = \"$AWS_KEY\"\n")"
( cd "$REPO21" && printf 'leak.sh -diff\n' > .gitattributes && "$GIT" add -A && "$GIT" commit -q -m attrs )
assert_eq "C21: a file the change marks -diff is still scanned" "ran aws_access_key_id" "$(scan_found "$REPO21")"
REPO22="$(_leak_repo ss-repo22 .env 'TOKEN=abc\n\0\n')"
assert_eq "C22: a .env git takes for binary is still found" "ran env_file" "$(scan_found "$REPO22")"
REPO23="$(_leak_repo ss-repo23 leak.sh "aws_access_key_id = \"$AWS_KEY\"\n")"
printf '[color]\n\tui = always\n' > "$TEST_TEMP_DIR/colour.gitconfig"
assert_eq "C23: a git config that colours every diff changes nothing" "ran aws_access_key_id" \
    "$(GIT_CONFIG_GLOBAL="$TEST_TEMP_DIR/colour.gitconfig" scan_found "$REPO23")"
REPO24="$(_leak_repo ss-repo24 leak.sh "aws_access_key_id = \"$AWS_KEY\"\n")"
"$GIT" -C "$REPO24" config diff.external true
assert_eq "C24: an external diff tool in the repository's config changes nothing" "ran aws_access_key_id" "$(scan_found "$REPO24")"
REPO25="$(setup_git_temp_repo ss-repo25)"
( cd "$REPO25" && printf 'FOO=\n' > .env.example && "$GIT" add -A && "$GIT" commit -q -m example \
    && "$GIT" checkout -q -b feature && "$GIT" mv .env.example .env && "$GIT" commit -q -m rename )
assert_eq "C25: a tracked file renamed to .env is found" "ran env_file" "$(scan_found "$REPO25")"

# ── Case 5: allowlisted fixture → pass ───────────────────────────────────────
# Same planted AWS key as C1, but the path is cleared by the allowlist file.
REPO5="$(setup_git_temp_repo ss-repo5)"
(
    cd "$REPO5"
    "$GIT" checkout -q -b feature
    mkdir -p tests/fixtures
    printf 'aws_access_key_id = "%s"\n' "$AWS_KEY" > tests/fixtures/fake-creds.sh
    "$GIT" add -A; "$GIT" commit -q -m "test: fixture"
)
ALLOW="$TEST_TEMP_DIR/allowlist.txt"
printf '# obvious test fixtures\ntests/fixtures/*\n' > "$ALLOW"
OUT5="$(run_scan "$REPO5" "$ALLOW")"
assert_json_key "C5: allowlisted fixture → outcome=pass" "$OUT5" '.outcome' "pass"

# ── Case 6: .env file path → fail (env_file rule) ────────────────────────────
REPO6="$(setup_git_temp_repo ss-repo6)"
(
    cd "$REPO6"
    "$GIT" checkout -q -b feature
    printf 'FOO=barvalue\n' > .env
    "$GIT" add -A; "$GIT" commit -q -m "chore: env"
)
OUT6="$(run_scan "$REPO6")"
assert_json_key "C6: .env path → outcome=fail" "$OUT6" '.outcome' "fail"
assert_json_key "C6: rule is env_file" "$OUT6" '.data.locations[0].rule' "env_file"

# ── Case 7: .env.example is NOT flagged (example variant excluded) → pass ─────
REPO7="$(setup_git_temp_repo ss-repo7)"
(
    cd "$REPO7"
    "$GIT" checkout -q -b feature
    printf 'FOO=changeme\n' > .env.example
    "$GIT" add -A; "$GIT" commit -q -m "docs: env example"
)
OUT7="$(run_scan "$REPO7")"
assert_json_key "C7: .env.example → outcome=pass" "$OUT7" '.outcome' "pass"

# ── Case 8: PEM private-key header matcher (direct, fragment-assembled) ───────
set +e; RULE8="$(_ss_scan_content "$PEM_HDR")"; set -e
assert_eq "C8: PEM header → private_key_header rule" "private_key_header" "$RULE8"

# ── Case 9: inline pragma allowlists a line in place → pass ──────────────────
REPO9="$(setup_git_temp_repo ss-repo9)"
(
    cd "$REPO9"
    "$GIT" checkout -q -b feature
    printf 'api_key = "%s"  # allowlist secret\n' "$CRED_VAL" > pragma.sh
    "$GIT" add -A; "$GIT" commit -q -m "feat: pragma"
)
OUT9="$(run_scan "$REPO9")"
assert_json_key "C9: inline pragma → outcome=pass" "$OUT9" '.outcome' "pass"

# SPEC ids below are the design's ids. The acceptance gate binds per-SPEC
# TESTFILEs by id, so an assertion carrying the wrong id leaves the SPEC it was
# supposed to prove verified by nothing.

# ── SPEC-1: unquoted bare shell form ─────────────────────────────────────────
set +e; RULE10="$(_ss_scan_content "api_key=${CRED_VAL}")"; set -e
assert_eq "[SPEC-1] C10: unquoted KEY=value → credential_assignment" "credential_assignment" "$RULE10"

set +e; RULE11="$(_ss_scan_content "export secret=${CRED_VAL}")"; set -e
assert_eq "[SPEC-1] C11: unquoted export KEY=value → credential_assignment" "credential_assignment" "$RULE11"

# ── SPEC-2: YAML colon form ──────────────────────────────────────────────────
set +e; RULE12="$(_ss_scan_content "token: ${CRED_VAL}")"; set -e
assert_eq "[SPEC-2] C12: unquoted YAML token: value → credential_assignment" "credential_assignment" "$RULE12"

# ── SPEC-5[guard]: the quoted form still matches — the change is additive ────
set +e; RULE15="$(_ss_scan_content "api_key = \"${CRED_VAL}\"")"; set -e
assert_eq "[SPEC-5] C15: quoted api_key = \"value\" still flagged" "credential_assignment" "$RULE15"

# ── Corpus sweep: every fixture line is its own assertion ────────────────────
# The corpora are the calibration record the issue asked for. Asserting per line
# (rather than a count) means a failure names the exact line that moved.
_CORPUS_DIR="$REPO_ROOT/tests/fixtures/secret-scan"

_corpus_pos=0
while IFS= read -r _cline || [[ -n "$_cline" ]]; do
    [[ -z "$_cline" || "$_cline" == \#* ]] && continue
    set +e; _crule="$(_ss_scan_content "$_cline")"; set -e
    assert_eq "[SPEC-3] true-pos: ${_cline}" "credential_assignment" "$_crule"
    _corpus_pos=$((_corpus_pos + 1))
done < "$_CORPUS_DIR/corpus-true-pos.txt"

_corpus_neg=0
while IFS= read -r _cline || [[ -n "$_cline" ]]; do
    [[ -z "$_cline" || "$_cline" == \#* ]] && continue
    set +e; _crule="$(_ss_scan_content "$_cline")"; set -e
    assert_eq "[SPEC-4] true-neg: ${_cline}" "" "$_crule"
    _corpus_neg=$((_corpus_neg + 1))
done < "$_CORPUS_DIR/corpus-true-neg.txt"

# ── Documented limitation, pinned so a future change has to notice it ────────
# Prose whose word right after the delimiter is >=8 characters still matches.
# It is NOT fixable by rejecting all-alphabetic values: that would also stop
# flagging `password=correcthorsebattery` (secret-scan:allow — prose, not a cred),
# and a false negative in a gate has no
# escape hatch while a false positive has the inline `secret-scan:allow` pragma.
# If this ever starts returning empty, the calibration moved — re-check that
# hand-written alphabetic passwords are still caught before accepting it.
set +e; RULE16="$(_ss_scan_content "Rotate the token: instructions are in the runbook.")"; set -e  # secret-scan:allow
assert_eq "C16: known limitation — long prose word after the delimiter is flagged" \
    "credential_assignment" "$RULE16"
set +e; RULE17="$(_ss_scan_content "password=correcthorsebattery")"; set -e  # secret-scan:allow
assert_eq "C17: the reason for C16 — an all-alphabetic password is still caught" \
    "credential_assignment" "$RULE17"

# A corpus that silently emptied (bad path, comment-prefix change) would make
# every SPEC-3/SPEC-4 assertion vacuously true, so assert it was actually read.
# The floors are deliberately below the current counts: they catch "the sweep
# stopped running", not "someone added a case".
[[ "$_corpus_pos" -ge 10 ]] \
    && assert_pass "[SPEC-3] true-pos corpus was non-empty ($_corpus_pos lines swept)" \
    || assert_fail "[SPEC-3] true-pos corpus must sweep >=10 lines" "swept $_corpus_pos"
[[ "$_corpus_neg" -ge 20 ]] \
    && assert_pass "[SPEC-4] true-neg corpus was non-empty ($_corpus_neg lines swept)" \
    || assert_fail "[SPEC-4] true-neg corpus must sweep >=20 lines" "swept $_corpus_neg"

# An allowlist file with CRLF line endings still clears its paths.
printf '# fixtures\r\ncreds.sh\r\n' > "$TEST_TEMP_DIR/allow-crlf.txt"
OUT30="$(run_scan "$REPO26" "$TEST_TEMP_DIR/allow-crlf.txt")"
assert_json_key "C30: an allowlist with CRLF line endings still clears its paths" "$OUT30" '.outcome' "pass"

# git's diff prefix settings move no file out of the test folders.
"$GIT" -C "$REPO26" config diff.srcPrefix src/; "$GIT" -C "$REPO26" config diff.dstPrefix dst/
run_scan "$REPO26" >/dev/null
assert_eq "C31: git's diff prefix settings move no file out of the test folders" "creds.sh" "$(_first_file)"

cleanup_test_env
print_test_results  # exits with $FAIL
