#!/usr/bin/env bash
# Tests: core/redaction/scope-redaction.sh — the chokepoint contract (ADR-004,
# ADR-043; #2379). Every prompt passes through it; it takes private paths out
# and changes nothing else. It needs no scope manifest.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../core/redaction/scope-redaction.sh
source "$REPO_ROOT/core/redaction/scope-redaction.sh"

print_test_header "core/redaction — chokepoint contract (ADR-004, #2379)"

setup_test_env "core-redaction"
INPUT="$TEST_TEMP_DIR/prompt.txt"
OUTPUT="$TEST_TEMP_DIR/redacted.txt"
export ZBUILD_REPO_ROOT="$TEST_TEMP_DIR/repo"; mkdir -p "$ZBUILD_REPO_ROOT"

cat > "$INPUT" <<'TXT'
Edit src/included/foo.ts and read /etc/hosts.
The token lives in .env and deploy/id_rsa.
Copy the key id_ed25519 over.
```
cat config/server.pem
```
TXT

print_test_section "needs no scope manifest"
rc=0; apply_scope_redaction "$INPUT" "$OUTPUT" "" "" 0 >/dev/null 2>&1 || rc=$?
assert_eq "redacts with no scope manifest" "0" "$rc"
_o="$(cat "$OUTPUT")"

print_test_section "takes private paths out, keeps the rest"
assert_contains "a repository path is kept" "$_o" "src/included/foo.ts"
assert_contains "a path outside the repository is kept" "$_o" "/etc/hosts"
for _p in .env deploy/id_rsa config/server.pem; do
    assert_eq "private path taken out: $_p" "0" "$(grep -cF -- "$_p" <<< "$_o" || true)"
done
assert_contains "a bare private file name (no folder, no dot) is taken out" "$_o" "Copy the key <private> over."
assert_contains "a private path inside a code fence is taken out too" "$_o" "cat <private>"
assert_eq "no out-of-scope marker" "0" "$(grep -c 'out-of-scope-context' <<< "$_o" || true)"

print_test_section "idempotent"
cp "$OUTPUT" "$TEST_TEMP_DIR/once.txt"
apply_scope_redaction "$TEST_TEMP_DIR/once.txt" "$TEST_TEMP_DIR/twice.txt" "" "" 0 >/dev/null 2>&1
assert_eq "applying it twice changes nothing" "$(cat "$TEST_TEMP_DIR/once.txt")" "$(cat "$TEST_TEMP_DIR/twice.txt")"

print_test_section "what it reports: bytes in and out, and the paths it took out"
# redaction.applied (ADR-004, ADR-043): the input's and output's sizes in bytes and how
# many private paths were taken out — a "<private>" already in the text is not
# one it took out; one awk reports all three (ADR-065).
# shellcheck source=../../core/event-bus/event-bus.sh
source "$REPO_ROOT/core/event-bus/event-bus.sh"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json" ZBUILD_RUN_ID=redact
export ZBUILD_EVENTS_JSONL="$TEST_TEMP_DIR/events.jsonl"; : > "$ZBUILD_EVENTS_JSONL"
printf 'keep <private> as it is; take .env and deploy/id_rsa out' > "$TEST_TEMP_DIR/r.txt"
apply_scope_redaction "$TEST_TEMP_DIR/r.txt" "$TEST_TEMP_DIR/r.out" "" "" 0 >/dev/null 2>&1
_ev="$(jq -r 'select(.type=="redaction.applied") | .data | "\(.size_before)|\(.size_after)|\(.redactions)"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
_sb="$(wc -c < "$TEST_TEMP_DIR/r.txt" | tr -d ' ')"; _sa="$(wc -c < "$TEST_TEMP_DIR/r.out" | tr -d ' ')"
assert_eq "sizes in bytes (no final newline), and two paths taken out" "$_sb|$_sa|2" "$_ev"
: > "$ZBUILD_EVENTS_JSONL"
printf 'café — take .env out' > "$TEST_TEMP_DIR/u.txt"
apply_scope_redaction "$TEST_TEMP_DIR/u.txt" "$TEST_TEMP_DIR/u.out" "" "" 0 >/dev/null 2>&1
_ev="$(jq -r 'select(.type=="redaction.applied") | .data | "\(.size_before)|\(.size_after)"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"
assert_eq "sizes in bytes, not characters" "$(wc -c < "$TEST_TEMP_DIR/u.txt" | tr -d ' ')|$(wc -c < "$TEST_TEMP_DIR/u.out" | tr -d ' ')" "$_ev"
printf 'old prompt text\n' > "$TEST_TEMP_DIR/e.out"; : > "$TEST_TEMP_DIR/e.txt"
apply_scope_redaction "$TEST_TEMP_DIR/e.txt" "$TEST_TEMP_DIR/e.out" "" "" 0 >/dev/null 2>&1
assert_eq "an empty input leaves an empty output, never an earlier one" "0" "$(wc -c < "$TEST_TEMP_DIR/e.out" | tr -d ' ')"
: > "$ZBUILD_EVENTS_JSONL"; printf 'ab\0cd .env\n' > "$TEST_TEMP_DIR/n.txt"
apply_scope_redaction "$TEST_TEMP_DIR/n.txt" "$TEST_TEMP_DIR/n.out" "" "" 0 >/dev/null 2>&1
assert_eq "a NUL in the text does not cut its size short" "$(wc -c < "$TEST_TEMP_DIR/n.txt" | tr -d ' ')" "$(jq -r 'select(.type=="redaction.applied") | .data.size_before' "$ZBUILD_EVENTS_JSONL" 2>/dev/null | tail -1)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
