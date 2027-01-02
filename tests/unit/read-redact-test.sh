#!/usr/bin/env bash
# tests/unit/read-redact-test.sh — what a read returns is held to the secret
# check before the model sees it, and the run says so (#2660, ADR-004).
#
# The hooks run for real, with the commands the router writes into the call's
# settings; only claude is stood in for (tests/lib/read-fence-fixture.sh). The
# secrets are made here at run time, from pieces.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/read-fence-fixture.sh
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
print_test_header "a read's result is held to the secret check (#2660)"
setup_test_env "read-redact"
zb_rf_setup

GH="gh""p_$(printf 'a%.0s' {1..36})"
GH2="gh""s_$(printf 'b%.0s' {1..36})"
AWS="AKI""A$(printf 'Q%.0s' {1..16})"
BEGIN="-----""BEGIN RSA PRIVATE"" KEY-----"
END="-----""END RSA PRIVATE"" KEY-----"
BODY1="MIIEowIBAAKbodyone" BODY2="c2Vjb25kbGluZQbodytwo"

R_PLUGIN="$(zb_rf_plugin reader 'read-files')"

# The result of a tool, in the tool's own shape.
_read_resp() { jq -cn --arg f "$RF_R/scripts/a.sh" --arg c "$1" '{type:"text", file:{filePath:$f, content:$c, numLines:3, startLine:1, totalLines:3}}'; }
_grep_resp() { jq -cn --arg c "$1" '{mode:"content", numFiles:0, filenames:[], content:$c, numLines:2}'; }
_glob_resp() { jq -cn --arg a "$1" --arg b "$2" '{filenames:[$a,$b], durationMs:3, numFiles:2, truncated:false}'; }
# _post <tool> <response> — the PostToolUse input the next call's hooks get.
_post() {
    jq -cn --arg t "$1" --argjson r "$2" --arg c "$RF_R" --arg f "$RF_R/scripts/a.sh" \
        '{hook_event_name:"PostToolUse", tool_name:$t, tool_input:{file_path:$f, path:$c, pattern:"x"}, tool_response:$r, cwd:$c}' \
        > "$RF_MOCK/post.json"
}
# _seen <tool> <response> → what the model is given after the call's hook.
_seen() {
    _post "$1" "$2"; : > "$RF_MOCK/answer"
    ( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
    local u; u="$(jq -cS '.hookSpecificOutput | select(.hookEventName == "PostToolUse") | .updatedToolOutput // empty' "$RF_MOCK/answer" 2>/dev/null)"
    if [[ -n "$u" ]]; then printf '%s' "$u"; else jq -cS . <<< "$2"; fi
}
_want() { jq -cS . <<< "$1"; }

# ── DSMASK ──────────────────────────────────────────────────────────────────
# Given — a file holding a token and a private key with BEGIN, body and END
_text=$'first line\nthe CI value is '"$GH"$' here\nbefore key\n'"$BEGIN"$'\n'"$BODY1"$'\n'"$BODY2"$'\n'"$END"$'\nafter key\nlast line'
# When — the result of a Read of it passes through the call's hook
_o="$(_seen Read "$(_read_resp "$_text")")"
# Then — <secret> where each value was, no key body, the rest as it was
assert_eq "[#2660/DSMASK-2] each value is <secret>; the rest and the shape are unchanged" \
    "$(_want "$(_read_resp $'first line\nthe CI value is <secret> here\nbefore key\n<secret>\nafter key\nlast line')")" "$_o"
for _v in "$GH" "$BODY1" "$BODY2"; do
    if [[ "$_o" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-2] the value is gone: ${_v:0:8}" "$_o"
    else assert_pass "[#2660/DSMASK-2] the value is gone: ${_v:0:8}"; fi
done
_o="$(_seen Read "$(_read_resp $'head\n'"$BEGIN"$'\n'"$BODY1"$'\n'"$BODY2")")"
assert_eq "[#2660/DSMASK-2] a key with no END line is masked to the end" "$(_want "$(_read_resp $'head\n<secret>')")" "$_o"
_o="$(_seen Read "$(_read_resp "one $GH two $GH2 three $AWS four")")"
assert_eq "[#2660/DSMASK-2] every value in one string" "$(_want "$(_read_resp 'one <secret> two <secret> three <secret> four')")" "$_o"
_o="$(_seen Read "$(_read_resp $'a\nPASS'$'WORD = "s3cretvalue tail words"\nAPI_'$'KEY=Zx9Qw8Er7Ty6\nz')")"
assert_contains "[#2660/DSMASK-2] a credential is masked" "$_o" "<secret>"
_c="$(jq -r '.file.content' <<< "$_o" 2>/dev/null)"
_lines=(); while IFS= read -r _l; do _lines+=("$_l"); done <<< "$_c"
assert_eq "[#2660/DSMASK-2] masking a credential removes no line" "4" "${#_lines[@]}"
assert_eq "[#2660/DSMASK-2] the line before a credential is as it was" "a" "${_lines[0]:-}"
assert_eq "[#2660/DSMASK-2] the line after a credential is as it was" "z" "${_lines[3]:-}"
assert_contains "[#2660/DSMASK-2] the first credential's name is kept" "${_lines[1]:-}" "PASSWORD"
assert_contains "[#2660/DSMASK-2] the second credential's name is kept" "${_lines[2]:-}" "API_KEY"
assert_eq "[#2660/DSMASK-2] nothing but the content changes" \
    "$(jq -cS 'del(.file.content)' <<< "$(_read_resp x)")" "$(jq -cS 'del(.file.content)' <<< "$_o" 2>/dev/null)"
for _v in s3cretvalue 'tail words' Zx9Qw8Er7Ty6; do
    if [[ "$_o" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-2] no part of a credential is left: $_v" "$_o"
    else assert_pass "[#2660/DSMASK-2] no part of a credential is left: $_v"; fi
done
# A JSON-style quoted key, and a value holding an escaped quote
_o="$(_seen Read "$(_read_resp $'{\n  "api_''key": "Zx9Qw8Er7Ty6uI",\n  "pass''word": "abcd1234XY\\"EfGh1234tail",\n  "keep": 1\n}')")"
_c="$(jq -r '.file.content' <<< "$_o" 2>/dev/null)"
for _v in Zx9Qw8Er7Ty6uI abcd1234XY EfGh1234tail; do
    if [[ -z "$_c" || "$_c" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-2] a quoted-key credential leaves no part: $_v" "$_c"
    else assert_pass "[#2660/DSMASK-2] a quoted-key credential leaves no part: $_v"; fi
done
assert_contains "[#2660/DSMASK-2] ...the field after it is as it was" "$_c" $'\n  "keep": 1\n}'
assert_contains "[#2660/DSMASK-2] ...and so is the line before it" "$_c" $'{\n  "api_key'
_clean="$(_read_resp $'plain line\nsecrets are discussed here\ntoken: ${{ secrets.X }}')"
assert_eq "[#2660/DSMASK-2] a result with no secret value is unchanged" "$(_want "$_clean")" "$(_seen Read "$_clean")"

# ── DSGRPM ──────────────────────────────────────────────────────────────────
# Given — matching lines that hold a secret value
_g="$(_grep_resp "scripts/a.sh:3:id $AWS end"$'\nscripts/a.sh:4:plain')"
# When — the Grep's result passes through the call's hook
_o="$(_seen Grep "$_g")"
# Then — <secret> where the value was
assert_eq "[#2660/DSGRPM-2] the search result is masked" \
    "$(_want "$(_grep_resp $'scripts/a.sh:3:id <secret> end\nscripts/a.sh:4:plain')")" "$_o"

# ── DSGLBM ──────────────────────────────────────────────────────────────────
# Given — a listing in which a file's name holds a secret value
_l="$(_glob_resp notes.txt "dir/$AWS.txt")"
# When — the Glob's result passes through the call's hook
_o="$(_seen Glob "$_l")"
# Then — <secret> where the value was
assert_eq "[#2660/DSGLBM-2] the listing is masked" "$(_want "$(_glob_resp notes.txt 'dir/<secret>.txt')")" "$_o"

# ── DSFAIL ──────────────────────────────────────────────────────────────────
_leak=$'around the value\nthe CI value is '"$GH"
# _ended <label> <answer> — the turn ends, saying why, with none of the result.
_ended() {
    assert_eq "[#2660/DSFAIL-2] $1: the turn is ended" "false" "$(jq -r '.continue' <<< "$2" 2>/dev/null)"
    assert_contains_regex "[#2660/DSFAIL-2] $1: saying why" "$(jq -r '.stopReason // ""' <<< "$2" 2>/dev/null)" "[Ss]ecret|[Rr]edact|[Mm]ask"
    if [[ "$2" == *"$GH"* || "$2" == *"around the value"* ]]; then assert_fail "[#2660/DSFAIL-2] $1: none of the result" "$2"
    else assert_pass "[#2660/DSFAIL-2] $1: none of the result"; fi
}
# Given — a result holding a secret, and a hook that cannot run the masking
mkdir -p "$RF_MOCK/badjq"
for _bad in 'exit 5' 'cat; exit 5'; do
    printf '#!/usr/bin/env bash\n%s\n' "$_bad" > "$RF_MOCK/badjq/jq"; chmod +x "$RF_MOCK/badjq/jq"
    _post Read "$(_read_resp "$_leak")"; : > "$RF_MOCK/answer"
    # When — the masking fails in the call's hook
    ( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
    # Then
    _ended "a jq that fails ($_bad)" "$(cat "$RF_MOCK/answer")"
done
# Cleanup
rm -rf "${RF_MOCK:?}/badjq"
# Given — the same, the definitions of a secret missing beside the hook
mkdir -p "$RF_T/nopat/core" "$RF_T/nopat/scripts"
cp -R "$REPO_ROOT/core/router" "$RF_T/nopat/core/"; cp -R "$REPO_ROOT/scripts/lib" "$RF_T/nopat/scripts/"
rm "$RF_T/nopat/scripts/lib/secret-patterns.sh"
_cmd="$(jq -r '.hooks.PostToolUse[0].hooks[0].command // ""' "$RF_MOCK/settings.json" 2>/dev/null)"
_cmd="${_cmd//"$REPO_ROOT/core/router/tool-hook.sh"/"$RF_T/nopat/core/router/tool-hook.sh"}"
# When
_o=""; [[ "$_cmd" == *"$RF_T/nopat/"* ]] && _o="$(eval "$_cmd" < "$RF_MOCK/post.json")"
# Then
_ended "no secret definitions" "$_o"

# ── DSMASK DSGRPM DSGLBM: a newer CLI ───────────────────────────────────────
# Given — CLIs newer than 2.1.319, each later only when compared as numbers
for _ver in 2.1.320 2.1.1000 2.2.0 3.0.0; do
    echo "$_ver (Claude Code)" > "$RF_MOCK/version"
    # When — a result holding a secret value passes the call's hook
    # Then — masked, as under 2.1.319
    assert_eq "[#2660/DSMASK-2] CLI $_ver: the Read's value is masked" \
        "$(_want "$(_read_resp 'id <secret> end')")" "$(_seen Read "$(_read_resp "id $GH end")")"
    assert_eq "[#2660/DSGRPM-2] CLI $_ver: the Grep's value is masked" \
        "$(_want "$(_grep_resp 'a:1:<secret>')")" "$(_seen Grep "$(_grep_resp "a:1:$AWS")")"
    assert_eq "[#2660/DSGLBM-2] CLI $_ver: the listing is masked" \
        "$(_want "$(_glob_resp n.txt 'd/<secret>.txt')")" "$(_seen Glob "$(_glob_resp n.txt "d/$AWS.txt")")"
done
# Cleanup
rm -f "$RF_MOCK/version"

# ── DSOLDC ──────────────────────────────────────────────────────────────────
# _withheld <tag> <label> — what the last call's hook answered and the run said.
_withheld() {
    local a; a="$(cat "$RF_MOCK/answer" 2>/dev/null)"
    assert_eq "[#2660/$1] $2: the turn is ended" "false" "$(jq -r '.continue' <<< "$a" 2>/dev/null)"
    assert_contains_regex "[#2660/$1] $2: saying why" "$(jq -r '.stopReason // ""' <<< "$a" 2>/dev/null)" "[Ss]ecret|[Rr]edact|[Mm]ask|[Vv]ersion|[Ww]ithh"
    if [[ "$a" == *"$GH"* || "$a" == *"around the value"* ]]; then assert_fail "[#2660/$1] $2: none of the result is passed on" "$a"
    else assert_pass "[#2660/$1] $2: none of the result is passed on"; fi
    assert_contains "[#2660/$1] $2: noted, and the run reports it withheld" "$(_event_lines)" "withheld"
}
_events() { grep -c '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_event_lines() { grep '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_old_cli() {  # <label> <version output> <version exit code>
    echo "$2" > "$RF_MOCK/version"; echo "$3" > "$RF_MOCK/version-rc"
    # Given — a result holding a secret value
    : > "$ZBUILD_EVENTS_JSONL"; : > "$RF_MOCK/answer"; _post Read "$(_read_resp "$_leak")"
    # When — it passes the call's hook
    ( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
    # Then
    _withheld DSOLDC-1 "$1"
}
# Given — a CLI older than 2.1.319 (2.1.40 is later only when compared as text),
# or one whose version cannot be told
_old_cli "CLI 2.1.318" "2.1.318 (Claude Code)" 0
_old_cli "CLI 2.1.40" "2.1.40 (Claude Code)" 0
_old_cli "CLI 2.0.999" "2.0.999 (Claude Code)" 0
_old_cli "CLI 1.9.500" "1.9.500 (Claude Code)" 0
_old_cli "no version printed" "" 0
_old_cli "no version in the output" "Claude Code" 0
_old_cli "claude --version fails" "" 1
# Cleanup
rm -f "$RF_MOCK/version" "$RF_MOCK/version-rc"

# ── DSDIED ──────────────────────────────────────────────────────────────────
# Given — a check of a read result that is killed before it answers: the jq it
# runs kills the hook script it was started by (the topmost process running it),
# and is the real jq for anything else
mkdir -p "$RF_MOCK/badjq"
printf '#!/usr/bin/env bash\nreal=%q killed=%q\n' "$(command -v jq)" "$RF_MOCK/killed" > "$RF_MOCK/badjq/jq"
cat >> "$RF_MOCK/badjq/jq" <<'KILL'
p=$PPID top=""
while [[ "$p" =~ ^[0-9]+$ ]] && (( p > 1 )); do
    c="$(ps -o command= -p "$p" 2>/dev/null)"
    [[ "$c" =~ ^[^[:space:]]*bash[[:space:]]+[^[:space:]]*tool-hook\.sh ]] && top="$p"
    p="$(ps -o ppid= -p "$p" 2>/dev/null)"; p="${p//[[:space:]]/}"
done
[[ -n "$top" ]] || exec "$real" "$@"
: > "$killed"
kill -KILL "$top"
exit 137
KILL
chmod +x "$RF_MOCK/badjq/jq"
: > "$ZBUILD_EVENTS_JSONL"; : > "$RF_MOCK/answer"; rm -f "$RF_MOCK/killed"
_post Read "$(_read_resp "$_leak")"
# When — the call's hook command for that result finishes
( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
# Then
assert_file_exists "[#2660/DSDIED-1] the check was killed before it answered" "$RF_MOCK/killed"
_withheld DSDIED-1 "a killed check"
# Cleanup
rm -rf "${RF_MOCK:?}/badjq"; rm -f "$RF_MOCK/killed"

# Given — an old CLI, and a result holding no secret value
echo "2.1.100 (Claude Code)" > "$RF_MOCK/version"
# When — it passes the call's hook
_o="$(_seen Read "$(_read_resp plain)")"
# Then — nothing is withheld: the turn goes on
assert_eq "[#2660/DSOLDC-1] an old CLI and no secret: the turn is not ended" "" \
    "$(jq -r 'select(.continue == false) | "ended"' "$RF_MOCK/answer" 2>/dev/null)"
# Cleanup
rm -f "$RF_MOCK/version"

# ── DSSAYS DSFSAY DSWHLD ────────────────────────────────────────────────────
# The warning's lines: what stderr says in words, the event's own name aside.
_warned() { grep -i "$1" "$RF_MOCK/stderr" 2>/dev/null | grep -v 'router\.read\.redacted' || true; }
_fresh() { : > "$ZBUILD_EVENTS_JSONL"; rm -f "$RF_MOCK/stderr" "$RF_MOCK/rc" "$RF_MOCK/calls"; }
_no_value() {  # <tag> <label>
    if grep -qF -e "$GH" -e "around the value" "$RF_MOCK/stderr" "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
        assert_fail "[#2660/$1] $2: neither the warning nor the event holds the result"
    else assert_pass "[#2660/$1] $2: neither the warning nor the event holds the result"; fi
}
# _said <tag> <label> — the event and a warning say a read result was redacted.
# A withheld result has the same event type, so the event must not say that.
_said() {
    if [[ "$(_event_lines)" != *router.read.redacted* || "$(_event_lines)" == *withheld* ]]; then
        assert_fail "[#2660/$1] $2: the event says redacted, not withheld" "$(_event_lines)"
    else assert_pass "[#2660/$1] $2: the event says redacted, not withheld"; fi
    assert_contains "[#2660/$1] $2: a warning says a result was redacted" "$(_warned redacted)" "redacted"
    assert_contains_regex "[#2660/$1] $2: ...a read's" "$(_warned redacted)" "[Rr]ead"
    _no_value "$1" "$2"
}

for _how in zb_rf_call zb_rf_loop; do
    # Given — a model call whose read returned a secret value that was redacted
    _fresh; _post Read "$(_read_resp "$_leak")"
    # When — the call ends successfully
    ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || true
    # Then — the event and the warning
    assert_eq "[#2660/DSSAYS-2] $_how: one router.read.redacted event" "1" "$(_events)"
    _said DSSAYS-2 "$_how"
    # The event is one the event bus knows: its type is read back from what the
    # router wrote (the router discards the bus's own unknown-type warning).
    # Asked for by the step that registers the type, not by a SPEC: no tag.
    _type="$(_event_lines | jq -r '.type' 2>/dev/null)"
    if [[ -n "$_type" ]] && eb_known_types_has "$_type" && ! eb_known_types_has "no.such.event"; then
        assert_pass "$_how: the event is a registered type"
    else assert_fail "$_how: the event is a registered type" "type: '${_type:-<no event>}'"; fi
    # A later call whose read held no secret says nothing.
    _post Read "$(_read_resp 'plain')"; rm -f "$RF_MOCK/stderr"
    ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || true
    assert_eq "[#2660/DSSAYS-2] $_how: a clean read adds no event" "1" "$(_events)"
    assert_eq "[#2660/DSSAYS-2] $_how: ...and no warning" "" "$(_warned redacted)"

    # Given — the same redacted read
    for _rc in 1 124; do
        _fresh; _post Read "$(_read_resp "$_leak")"; echo "$_rc" > "$RF_MOCK/rc"
        # When — the model call fails
        _got=0; ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
        # Then — the event and the warning all the same
        # A loop try that times out returns 0 by design (a timeout is never
        # fatal); the loop reports it as a router_timeout yield instead.
        if [[ "$_how" == zb_rf_loop && "$_rc" == 124 ]]; then
            assert_contains "[#2660/DSFSAY-2] $_how, claude rc $_rc: the try timed out" \
                "$(grep '"loop\.timeout_yield"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)" "router_timeout"
        else
            assert_gt "[#2660/DSFSAY-2] $_how, claude rc $_rc: the call failed" "$_got" 0
        fi
        assert_gt "[#2660/DSFSAY-2] $_how, claude rc $_rc: a router.read.redacted event" "$(_events)" 0
        _said DSFSAY-2 "$_how, claude rc $_rc"

        # Given — a read that held no secret
        _fresh; _post Read "$(_read_resp 'plain')"; echo "$_rc" > "$RF_MOCK/rc"
        : > "$RF_MOCK/stderr"
        # When — the model call fails the same way
        _got=0; ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
        # Then — nothing is said about a read
        assert_file_exists "[#2660/DSFSAY-2] $_how, claude rc $_rc, clean read: the model was called" "$RF_MOCK/calls"
        if [[ "$_how" == zb_rf_loop && "$_rc" == 124 ]]; then
            assert_contains "[#2660/DSFSAY-2] $_how, claude rc $_rc, clean read: the try timed out" \
                "$(grep '"loop\.timeout_yield"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)" "router_timeout"
        else
            assert_gt "[#2660/DSFSAY-2] $_how, claude rc $_rc, clean read: the call failed" "$_got" 0
        fi
        assert_eq "[#2660/DSFSAY-2] $_how, claude rc $_rc, clean read: no event" "0" "$(_events)"
        assert_eq "[#2660/DSFSAY-2] $_how, claude rc $_rc, clean read: no warning" "" "$(_warned redacted)"
    done
    # Cleanup
    rm -f "$RF_MOCK/rc"
done

for _how in zb_rf_call zb_rf_loop; do
    # Given — a model call whose read result could not be masked
    mkdir -p "$RF_MOCK/badjq"; printf '#!/usr/bin/env bash\nexit 5\n' > "$RF_MOCK/badjq/jq"; chmod +x "$RF_MOCK/badjq/jq"
    _fresh; _post Read "$(_read_resp "$_leak")"
    # When — the router finishes that call
    ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || true
    # Then — the event and the warning say it was withheld
    assert_eq "[#2660/DSWHLD-2] $_how: one router.read.redacted event" "1" "$(_events)"
    assert_contains "[#2660/DSWHLD-2] $_how: ...saying the result was withheld" "$(_event_lines)" "withheld"
    assert_contains "[#2660/DSWHLD-2] $_how: a warning says a result was withheld" "$(_warned withheld)" "withheld"
    assert_contains_regex "[#2660/DSWHLD-2] $_how: ...a read's" "$(_warned withheld)" "[Rr]ead"
    _no_value DSWHLD-2 "$_how, withheld"
    # Cleanup
    rm -rf "${RF_MOCK:?}/badjq"
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
