#!/usr/bin/env bash
# tests/unit/read-record-test.sh — the record of a call's redacted reads: the
# call cannot change it, and losing it never passes as a clean call; and no call
# has the CLI attach the files its prompt names (#2660, ADR-004).
#
# The router and its hooks run for real; only claude is stood in for
# (tests/lib/read-fence-fixture.sh). The secrets are made here, from pieces.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/read-fence-fixture.sh
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
print_test_header "the record of redacted reads, and no attached files (#2660)"
setup_test_env "read-record"
zb_rf_setup

GH="gh""p_$(printf 'a%.0s' {1..36})"
_leak=$'around the value\nthe CI value is '"$GH"
R_PLUGIN="$(zb_rf_plugin reader 'read-files')"
N_PLUGIN="$(zb_rf_plugin notools '')"
W_PLUGIN="$(zb_rf_plugin writer 'read-files, edit-files, run-commands')"

_post_leak() {
    jq -cn --arg c "$_leak" --arg d "$RF_R" --arg f "$RF_R/scripts/a.sh" \
        '{hook_event_name:"PostToolUse", tool_name:"Read", tool_input:{file_path:$f}, cwd:$d,
          tool_response:{type:"text", file:{filePath:$f, content:$c, numLines:2, startLine:1, totalLines:2}}}' \
        > "$RF_MOCK/post.json"
}
_events() { grep '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_fresh() { : > "$ZBUILD_EVENTS_JSONL"; rm -rf "$RF_MOCK/stderr" "$RF_MOCK/calls" "$RF_MOCK/stdout" "$RF_MOCK/log-seen"; }

# ── DSATCH ──────────────────────────────────────────────────────────────────
for _case in "zb_rf_call|$R_PLUGIN|a reading call" "zb_rf_call|$N_PLUGIN|a call with no tools" \
    "zb_rf_call|$W_PLUGIN|a writing call" "zb_rf_loop|$R_PLUGIN|a loop call"; do
    IFS='|' read -r _how _pl _what <<< "$_case"
    # Given — a model call of a stage
    _fresh
    # When — the router makes the call
    ( "$_how" "$_pl" ) >/dev/null 2>&1 || true
    # Then — the CLI's settings turn file mentions off
    assert_eq "[#2660/DSATCH-1] $_what: CLAUDE_CODE_DISABLE_FILE_MENTIONS is 1" "1" \
        "$(jq -r '.env.CLAUDE_CODE_DISABLE_FILE_MENTIONS // "<unset>"' "$RF_MOCK/settings.json" 2>/dev/null)"
done

# ── DSLOGD ──────────────────────────────────────────────────────────────────
# Given — a model call with read-files
_fresh
# When — the router makes the call
( zb_rf_call "$W_PLUGIN" ) >/dev/null 2>&1 || true
# Then — an Edit of the file its hook records in is refused
_log="$(zb_rf_mask_log "$RF_MOCK/settings.json")"
assert_contains "[#2660/DSLOGD-1] the call's hook names a record" "$_log" "/"
assert_eq "[#2660/DSLOGD-1] the settings deny an Edit of it" "yes" \
    "$(jq -r --arg r "Edit(/$_log)" 'if (.permissions.deny // []) | index($r) then "yes" else "no" end' "$RF_MOCK/settings.json" 2>/dev/null)"

# ── DSUNW ───────────────────────────────────────────────────────────────────
# Given — a read result holding a secret value, and the call's own hook
_fresh; _post_leak; : > "$RF_MOCK/answer"
( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
_cmd="$(jq -r '.hooks.PostToolUse[0].hooks[0].command // ""' "$RF_MOCK/settings.json" 2>/dev/null)"
_log="$(zb_rf_mask_log "$RF_MOCK/settings.json")"
# ...whose record cannot be written: a folder stands where the file was
[[ -n "$_log" ]] && rm -f "$_log" && mkdir -p "$_log"
# When — the result passes through the hook
_o=""; [[ -n "$_log" ]] && _o="$(eval "$_cmd" < "$RF_MOCK/post.json" 2>/dev/null)"
# Then — the turn is ended, saying why, with none of the result
assert_eq "[#2660/DSUNW-1] the answer ends the model's turn" "false" "$(jq -r '.continue' <<< "$_o" 2>/dev/null)"
assert_contains_regex "[#2660/DSUNW-1] ...saying why" "$(jq -r '.stopReason // ""' <<< "$_o" 2>/dev/null)" \
    "[Ss]ecret|[Rr]edact|[Mm]ask|[Rr]ecord"
if [[ -z "$_o" || "$_o" == *"$GH"* || "$_o" == *"around the value"* ]]; then
    assert_fail "[#2660/DSUNW-1] the answer holds nothing of the result" "${_o:-<no answer>}"
else assert_pass "[#2660/DSUNW-1] the answer holds nothing of the result"; fi
# Given — the same, its record writable again
[[ -n "$_log" ]] && rm -rf "$_log" && : > "$_log"
# When
_o=""; [[ -n "$_log" ]] && _o="$(eval "$_cmd" < "$RF_MOCK/post.json" 2>/dev/null)"
# Then — the turn goes on, the result replaced
assert_contains "[#2660/DSUNW-1] with a writable record the result is replaced" "$_o" "updatedToolOutput"
assert_eq "[#2660/DSUNW-1] ...and the turn is not ended" "true" "$(jq -r '.continue != false' <<< "$_o" 2>/dev/null)"
# Cleanup
rm -f "$RF_MOCK/post.json"

# ── DSGONE ──────────────────────────────────────────────────────────────────
# The stand-in loses the record while the call is still running.
_lose() {  # <gone|folder>
    cat > "$RF_MOCK/during.sh" <<DURING
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
log="\$(zb_rf_mask_log "\$ZB_RF_SETTINGS")"
[[ -n "\$log" && -f "\$log" ]] || exit 0
printf '%s' "\$log" > "$RF_MOCK/log-seen"
rm -f "\$log"
[[ "$1" == folder ]] && mkdir -p "\$log"
exit 0
DURING
}
for _case in "zb_rf_call|gone" "zb_rf_call|folder" "zb_rf_loop|gone" "zb_rf_loop|folder"; do
    IFS='|' read -r _how _what <<< "$_case"
    # Given — a model call with read-files whose record is gone or cannot be written
    _fresh; _lose "$_what"
    # When — the CLI ends the call successfully with a reply
    _rc=0; ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || _rc=$?
    # Then — the router returns failure and the run says a result was withheld
    assert_file_exists "[#2660/DSGONE-1] $_how, record $_what: the call had a record to lose" "$RF_MOCK/log-seen"
    assert_gt "[#2660/DSGONE-1] $_how, record $_what: the router returns failure" "$_rc" 0
    assert_contains "[#2660/DSGONE-1] $_how, record $_what: the event says withheld" "$(_events)" "withheld"
    # Cleanup
    [[ -f "$RF_MOCK/log-seen" ]] && rm -rf "$(cat "$RF_MOCK/log-seen")"
    rm -f "$RF_MOCK/during.sh"
done
for _how in zb_rf_call zb_rf_loop; do
    # Given — the same call, its record left alone
    _fresh
    # When
    _rc=0; ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || _rc=$?
    # Then — it succeeds and nothing is said
    assert_eq "[#2660/DSGONE-1] $_how, record kept: the call succeeds" "0" "$_rc"
    assert_eq "[#2660/DSGONE-1] $_how, record kept: no event" "" "$(_events)"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
