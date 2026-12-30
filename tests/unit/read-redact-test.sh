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
assert_eq "[#2660/DSMASK-1] each value is <secret>; the rest and the shape are unchanged" \
    "$(_want "$(_read_resp $'first line\nthe CI value is <secret> here\nbefore key\n<secret>\nafter key\nlast line')")" "$_o"
for _v in "$GH" "$BODY1" "$BODY2"; do
    if [[ "$_o" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-1] the value is gone: ${_v:0:8}" "$_o"
    else assert_pass "[#2660/DSMASK-1] the value is gone: ${_v:0:8}"; fi
done
_o="$(_seen Read "$(_read_resp $'head\n'"$BEGIN"$'\n'"$BODY1"$'\n'"$BODY2")")"
assert_eq "[#2660/DSMASK-1] a key with no END line is masked to the end" "$(_want "$(_read_resp $'head\n<secret>')")" "$_o"
_o="$(_seen Read "$(_read_resp "one $GH two $GH2 three $AWS four")")"
assert_eq "[#2660/DSMASK-1] every value in one string" "$(_want "$(_read_resp 'one <secret> two <secret> three <secret> four')")" "$_o"
_o="$(_seen Read "$(_read_resp $'a\nPASS'$'WORD = "s3cretvalue tail words"\nAPI_'$'KEY=Zx9Qw8Er7Ty6\nz')")"
assert_contains "[#2660/DSMASK-1] a credential is masked" "$_o" "<secret>"
_c="$(jq -r '.file.content' <<< "$_o" 2>/dev/null)"
_lines=(); while IFS= read -r _l; do _lines+=("$_l"); done <<< "$_c"
assert_eq "[#2660/DSMASK-1] masking a credential removes no line" "4" "${#_lines[@]}"
assert_eq "[#2660/DSMASK-1] the line before a credential is as it was" "a" "${_lines[0]:-}"
assert_eq "[#2660/DSMASK-1] the line after a credential is as it was" "z" "${_lines[3]:-}"
assert_contains "[#2660/DSMASK-1] the first credential's name is kept" "${_lines[1]:-}" "PASSWORD"
assert_contains "[#2660/DSMASK-1] the second credential's name is kept" "${_lines[2]:-}" "API_KEY"
assert_eq "[#2660/DSMASK-1] nothing but the content changes" \
    "$(jq -cS 'del(.file.content)' <<< "$(_read_resp x)")" "$(jq -cS 'del(.file.content)' <<< "$_o" 2>/dev/null)"
for _v in s3cretvalue 'tail words' Zx9Qw8Er7Ty6; do
    if [[ "$_o" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-1] no part of a credential is left: $_v" "$_o"
    else assert_pass "[#2660/DSMASK-1] no part of a credential is left: $_v"; fi
done
# A JSON-style quoted key, and a value holding an escaped quote
_o="$(_seen Read "$(_read_resp $'{\n  "api_''key": "Zx9Qw8Er7Ty6uI",\n  "pass''word": "abcd1234XY\\"EfGh1234tail",\n  "keep": 1\n}')")"
_c="$(jq -r '.file.content' <<< "$_o" 2>/dev/null)"
for _v in Zx9Qw8Er7Ty6uI abcd1234XY EfGh1234tail; do
    if [[ -z "$_c" || "$_c" == *"$_v"* ]]; then assert_fail "[#2660/DSMASK-1] a quoted-key credential leaves no part: $_v" "$_c"
    else assert_pass "[#2660/DSMASK-1] a quoted-key credential leaves no part: $_v"; fi
done
assert_contains "[#2660/DSMASK-1] ...the field after it is as it was" "$_c" $'\n  "keep": 1\n}'
assert_contains "[#2660/DSMASK-1] ...and so is the line before it" "$_c" $'{\n  "api_key'
_clean="$(_read_resp $'plain line\nsecrets are discussed here\ntoken: ${{ secrets.X }}')"
assert_eq "[#2660/DSMASK-1] a result with no secret value is unchanged" "$(_want "$_clean")" "$(_seen Read "$_clean")"

# ── DSGRPM ──────────────────────────────────────────────────────────────────
# Given — matching lines that hold a secret value
_g="$(_grep_resp "scripts/a.sh:3:id $AWS end"$'\nscripts/a.sh:4:plain')"
# When — the Grep's result passes through the call's hook
_o="$(_seen Grep "$_g")"
# Then — <secret> where the value was
assert_eq "[#2660/DSGRPM-1] the search result is masked" \
    "$(_want "$(_grep_resp $'scripts/a.sh:3:id <secret> end\nscripts/a.sh:4:plain')")" "$_o"

# ── DSGLBM ──────────────────────────────────────────────────────────────────
# Given — a listing in which a file's name holds a secret value
_l="$(_glob_resp notes.txt "dir/$AWS.txt")"
# When — the Glob's result passes through the call's hook
_o="$(_seen Glob "$_l")"
# Then — <secret> where the value was
assert_eq "[#2660/DSGLBM-1] the listing is masked" "$(_want "$(_glob_resp notes.txt 'dir/<secret>.txt')")" "$_o"

# ── DSFAIL ──────────────────────────────────────────────────────────────────
_leak=$'around the value\nthe CI value is '"$GH"
# _ended <label> <answer> — the turn ends, saying why, with none of the result.
_ended() {
    assert_eq "[#2660/DSFAIL-1] $1: the turn is ended" "false" "$(jq -r '.continue' <<< "$2" 2>/dev/null)"
    assert_contains_regex "[#2660/DSFAIL-1] $1: saying why" "$(jq -r '.stopReason // ""' <<< "$2" 2>/dev/null)" "[Ss]ecret|[Rr]edact|[Mm]ask"
    if [[ "$2" == *"$GH"* || "$2" == *"around the value"* ]]; then assert_fail "[#2660/DSFAIL-1] $1: none of the result" "$2"
    else assert_pass "[#2660/DSFAIL-1] $1: none of the result"; fi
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

# ── DSSAYS DSFSAY DSWHLD ────────────────────────────────────────────────────
_events() { grep -c '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_event_lines() { grep '"router\.read\.redacted"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
# The warning's lines: what stderr says in words, the event's own name aside.
_warned() { grep -i "$1" "$RF_MOCK/stderr" 2>/dev/null | grep -v 'router\.read\.redacted' || true; }
_fresh() { : > "$ZBUILD_EVENTS_JSONL"; rm -f "$RF_MOCK/stderr" "$RF_MOCK/rc" "$RF_MOCK/calls"; }
_no_value() {  # <tag> <label>
    if grep -qF -e "$GH" -e "around the value" "$RF_MOCK/stderr" "$ZBUILD_EVENTS_JSONL" 2>/dev/null; then
        assert_fail "[#2660/$1] $2: neither the warning nor the event holds the result"
    else assert_pass "[#2660/$1] $2: neither the warning nor the event holds the result"; fi
}
# _said <tag> <label> — a warning that a read result was redacted.
_said() {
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
    assert_eq "[#2660/DSSAYS-1] $_how: one router.read.redacted event" "1" "$(_events)"
    if [[ "$(_event_lines)" == *withheld* ]]; then assert_fail "[#2660/DSSAYS-1] $_how: a masked result is not said to be withheld" "$(_event_lines)"
    else assert_pass "[#2660/DSSAYS-1] $_how: a masked result is not said to be withheld"; fi
    _said DSSAYS-1 "$_how"
    # The event is one the event bus knows: its type is read back from what the
    # router wrote (the router discards the bus's own unknown-type warning).
    _type="$(_event_lines | jq -r '.type' 2>/dev/null)"
    if [[ -n "$_type" ]] && eb_known_types_has "$_type" && ! eb_known_types_has "no.such.event"; then
        assert_pass "[#2660/DSSAYS-1] $_how: the event is a registered type"
    else assert_fail "[#2660/DSSAYS-1] $_how: the event is a registered type" "type: '${_type:-<no event>}'"; fi
    # A later call whose read held no secret says nothing.
    _post Read "$(_read_resp 'plain')"; rm -f "$RF_MOCK/stderr"
    ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || true
    assert_eq "[#2660/DSSAYS-1] $_how: a clean read adds no event" "1" "$(_events)"
    assert_eq "[#2660/DSSAYS-1] $_how: ...and no warning" "" "$(_warned redacted)"

    # Given — the same redacted read
    for _rc in 1 124; do
        _fresh; _post Read "$(_read_resp "$_leak")"; echo "$_rc" > "$RF_MOCK/rc"
        # When — the model call fails
        _got=0; ( "$_how" "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
        # Then — the event and the warning all the same
        # A loop try that times out returns 0 by design (a timeout is never
        # fatal); the loop reports it as a router_timeout yield instead.
        if [[ "$_how" == zb_rf_loop && "$_rc" == 124 ]]; then
            assert_contains "[#2660/DSFSAY-1] $_how, claude rc $_rc: the try timed out" \
                "$(grep '"loop\.timeout_yield"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true)" "router_timeout"
        else
            assert_gt "[#2660/DSFSAY-1] $_how, claude rc $_rc: the call failed" "$_got" 0
        fi
        assert_gt "[#2660/DSFSAY-1] $_how, claude rc $_rc: a router.read.redacted event" "$(_events)" 0
        _said DSFSAY-1 "$_how, claude rc $_rc"
    done
    # Cleanup
    rm -f "$RF_MOCK/rc"
done

# Given — a model call whose read result could not be masked
mkdir -p "$RF_MOCK/badjq"; printf '#!/usr/bin/env bash\nexit 5\n' > "$RF_MOCK/badjq/jq"; chmod +x "$RF_MOCK/badjq/jq"
_fresh; _post Read "$(_read_resp "$_leak")"
# When — the router finishes that call
( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
# Then — the event and the warning say it was withheld
assert_eq "[#2660/DSWHLD-1] one router.read.redacted event" "1" "$(_events)"
assert_contains "[#2660/DSWHLD-1] ...saying the result was withheld" "$(_event_lines)" "withheld"
assert_contains "[#2660/DSWHLD-1] a warning says a result was withheld" "$(_warned withheld)" "withheld"
assert_contains_regex "[#2660/DSWHLD-1] ...a read's" "$(_warned withheld)" "[Rr]ead"
_no_value DSWHLD-1 "withheld"
# Cleanup
rm -rf "${RF_MOCK:?}/badjq"

# ── DSPLCW DSPLCE DSPLCB DSPLCK DSNOTE ──────────────────────────────────────
export ZBUILD_STATE_DIR="$RF_T/state-pl"
mkdir -p "$ZBUILD_STATE_DIR/artifacts/notes"
W_PLUGIN="$(zb_rf_plugin writer 'read-files, edit-files, run-commands')"
_notes=""; stage_notes_path_v _notes "$ZBUILD_STATE_DIR" writer
_f="$RF_R/scripts/a.sh" _h1="$RF_R/scripts/holds.sh"
echo 'key=<secret>' > "$_h1"

_w() { jq -cn --arg f "$1" --arg c "$2" '{tool_name:"Write", tool_input:{file_path:$f, content:$c}}'; }
_e() { jq -cn --arg f "$1" --arg o "$2" --arg n "$3" '{tool_name:"Edit", tool_input:{file_path:$f, old_string:$o, new_string:$n}}'; }
_b() { jq -cn --arg c "$1" '{tool_name:"Bash", tool_input:{command:$c}}'; }
# _asked <read content> <tool call>... — one model call: a read returns the
# content, then the model asks for each tool call. Answers in $RF_MOCK/after-N.
_asked() {
    local content="$1"; shift
    _post Read "$(_read_resp "$content")"
    printf '%s\n' "$@" > "$RF_MOCK/after.jsonl"
    rm -f "$RF_MOCK"/after-[0-9]*
    ( zb_rf_call "$W_PLUGIN" ) >/dev/null 2>&1 || true
}
# _is <n> → allow, deny, or not-asked when the call never put question n.
_is() {
    [[ -f "$RF_MOCK/after-$1" ]] || { echo not-asked; return 0; }
    local d; d="$(jq -r '.hookSpecificOutput.permissionDecision // "allow"' "$RF_MOCK/after-$1" 2>/dev/null)"
    echo "${d:-allow}"
}
# A "do not" about writing it, in one sentence: saying only that it was redacted,
# or that this call is refused, tells the model nothing about its next try.
_DONT="([Dd]o not|[Dd]on.t|[Mm]ust not|[Mm]ay not|[Ss]hould not|[Nn]ever|[Cc]an ?not|[Cc]an.t)[^.]*([Ww]rit|[Aa]dd|[Pp]ut|[Cc]op)"
_DONT+="|([Ww]rit|[Aa]dd|[Cc]op)[^.]*(must not|may not|should not|not allowed|forbidden)"
_told() {  # <tag> <n> — the reason: redacted from what was read, do not write it
    local why; why="$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' "$RF_MOCK/after-$2" 2>/dev/null)"
    assert_contains "[#2660/$1] the reason names the placeholder" "$why" "<secret>"
    assert_contains_regex "[#2660/$1] ...says it was redacted" "$why" "[Rr]edact"
    assert_contains_regex "[#2660/$1] ...says not to write the placeholder" "$why" "$_DONT"
}

# Given — a read result of the call was redacted
# When — the model asks to Write, Edit or run a command
_asked "$_leak" \
    "$(_w "$_f" 'key=<secret>')" \
    "$(_w "$_h1" $'key=<secret>\nother=<secret>')" \
    "$(_w "$RF_R/scripts/new.sh" '<secret>')" \
    "$(_w "$_h1" $'key=<secret>\nmore')" \
    "$(_e "$_f" 'new()' 'key=<secret>')" \
    "$(_e "$_h1" 'key=<secret>' '<secret> <secret>')" \
    "$(_e "$_h1" 'key=<secret>' 'name=<secret>')" \
    "$(_b "sed -i 's/new/<secret>/' scripts/a.sh")" \
    "$(_b 'ls scripts')" \
    "$(_e "$_f" 'new()' 'newer()')" \
    "$(_w "$_notes" 'saw key=<secret>')"
# Then
assert_eq "[#2660/DSPLCW-1] a Write adding the placeholder is refused" "deny" "$(_is 1)"
_told DSPLCW-1 1
assert_eq "[#2660/DSPLCW-1] a Write with one more placeholder than the file holds is refused" "deny" "$(_is 2)"
assert_eq "[#2660/DSPLCW-1] a new file holding the placeholder is refused" "deny" "$(_is 3)"
assert_eq "[#2660/DSPLCW-1] a Write keeping the file's own number is allowed" "allow" "$(_is 4)"
assert_eq "[#2660/DSPLCE-1] an Edit adding the placeholder is refused" "deny" "$(_is 5)"
_told DSPLCE-1 5
assert_eq "[#2660/DSPLCE-1] an Edit with one more placeholder than it replaces is refused" "deny" "$(_is 6)"
assert_eq "[#2660/DSPLCE-1] an Edit keeping the replaced text's number is allowed" "allow" "$(_is 7)"
assert_eq "[#2660/DSPLCB-1] a command holding the placeholder is refused" "deny" "$(_is 8)"
_told DSPLCB-1 8
assert_eq "[#2660/DSPLCB-1] a command without it is allowed" "allow" "$(_is 9)"
assert_eq "[#2660/DSPLCK-1] an Edit adding no placeholder is allowed" "allow" "$(_is 10)"
assert_eq "[#2660/DSNOTE-1] the notes file may be written, placeholder and all" "allow" "$(_is 11)"

# Given — a call in which nothing was redacted (after one that had a redaction)
# When — the model asks for the same kinds of write
_asked 'plain' "$(_w "$_f" 'key=<secret>')" "$(_e "$_f" 'new()' 'key=<secret>')" "$(_b 'echo "<secret>"')"
# Then — allowed
assert_eq "[#2660/DSPLCW-1] with nothing redacted, the Write is allowed" "allow" "$(_is 1)"
assert_eq "[#2660/DSPLCE-1] with nothing redacted, the Edit is allowed" "allow" "$(_is 2)"
assert_eq "[#2660/DSPLCB-1] with nothing redacted, the command is allowed" "allow" "$(_is 3)"
# Cleanup
rm -f "$RF_MOCK/after.jsonl" "$RF_MOCK"/after-[0-9]* "$_h1"
unset ZBUILD_STATE_DIR

# ── DSWFLS DSWFLL ───────────────────────────────────────────────────────────
_loops_done() { grep -c '"loop\.complete"' "$ZBUILD_EVENTS_JSONL" 2>/dev/null || true; }
_bad_jq() { mkdir -p "$RF_MOCK/badjq"; printf '#!/usr/bin/env bash\nexit 5\n' > "$RF_MOCK/badjq/jq"; chmod +x "$RF_MOCK/badjq/jq"; }
# Given — model calls whose read result could not be checked, and as the other
# side calls whose read result was redacted
# When — the CLI ends each successfully, its reply holding the done word
_fresh; _post Read "$(_read_resp "$_leak")"
_got=0; ( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
# Then
assert_eq "[#2660/DSWFLS-1] a redacted read: the call succeeds" "0" "$_got"
assert_contains "[#2660/DSWFLS-1] ...and its reply is the answer" "$(cat "$RF_MOCK/stdout" 2>/dev/null)" "OK"
_fresh; _got=0; ( zb_rf_loop "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
assert_eq "[#2660/DSWFLL-1] a redacted read: the loop succeeds" "0" "$_got"
assert_eq "[#2660/DSWFLL-1] ...and ends as done" "1" "$(_loops_done)"
_bad_jq
_fresh; rm -f "$RF_MOCK/stdout"
_got=0; ( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
assert_gt "[#2660/DSWFLS-1] a withheld read: the router returns failure" "$_got" 0
assert_file_exists "[#2660/DSWFLS-1] the CLI was called" "$RF_MOCK/calls"
if grep -q 'OK' "$RF_MOCK/stdout" 2>/dev/null; then assert_fail "[#2660/DSWFLS-1] the reply is not handed back" "$(cat "$RF_MOCK/stdout")"
else assert_pass "[#2660/DSWFLS-1] the reply is not handed back"; fi
_fresh; _got=0; ( zb_rf_loop "$R_PLUGIN" ) >/dev/null 2>&1 || _got=$?
assert_file_exists "[#2660/DSWFLL-1] the CLI was called" "$RF_MOCK/calls"
assert_gt "[#2660/DSWFLL-1] a withheld read: the loop returns failure" "$_got" 0
assert_eq "[#2660/DSWFLL-1] ...and does not end as done" "0" "$(_loops_done)"
# Cleanup
rm -rf "${RF_MOCK:?}/badjq"

# ── DSDEAD ──────────────────────────────────────────────────────────────────
# Given — a call with read-files, and a mask check whose process is killed: the
# first jq it runs kills the hook (every process running tool-hook.sh) and
# itself; later ones are the real jq
mkdir -p "$RF_MOCK/badjq"
cat > "$RF_MOCK/badjq/jq" <<KILL
#!/usr/bin/env bash
mark="$RF_MOCK/killed" real="$(command -v jq)"
KILL
cat >> "$RF_MOCK/badjq/jq" <<'KILL'
[[ -e "$mark" ]] && exec "$real" "$@"
: > "$mark"
# ps, not /proc: macOS has no /proc. A hook is a process whose script is
# tool-hook.sh; a shell that only names it in a -c string is not one.
re='^([^ ]*/tool-hook\.sh|([^ ]*/)?(env )?([^ ]*/)?bash( -[abd-zA-Z]+| --[a-z]+)* [^ ]*/tool-hook\.sh)( |$)'
p=$PPID hooks=()
while [[ -n "$p" ]] && (( p > 1 )); do
    args="$(ps -ww -o args= -p "$p")"
    [[ "$args" =~ $re ]] && hooks+=("$p")
    read -r p <<< "$(ps -o ppid= -p "$p")"
done
if (( ${#hooks[@]} )); then
    printf '%s\n' "${hooks[@]}" > "$mark-hooks"
    kill -9 "${hooks[@]}"
fi
kill -9 $$
KILL
chmod +x "$RF_MOCK/badjq/jq"
_fresh; _post Read "$(_read_resp "$_leak")"; : > "$RF_MOCK/answer"; rm -f "$RF_MOCK/killed" "$RF_MOCK/killed-hooks"
# When — the check dies before it answers
( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
# Then — the turn is ended, and the run says the result was withheld
assert_file_exists "[#2660/DSDEAD-1] the check was run" "$RF_MOCK/killed"
if [[ -s "$RF_MOCK/killed-hooks" ]]; then assert_pass "[#2660/DSDEAD-1] the hook's process was found and killed"
else assert_fail "[#2660/DSDEAD-1] the hook's process was found and killed" "no tool-hook.sh process above the check"; fi
assert_eq "[#2660/DSDEAD-1] the hook answers that the turn is ended" "false" "$(jq -r '.continue' "$RF_MOCK/answer" 2>/dev/null)"
assert_contains "[#2660/DSDEAD-1] the event says withheld" "$(_event_lines)" "withheld"
assert_contains "[#2660/DSDEAD-1] the warning says withheld" "$(_warned withheld)" "withheld"
# Given — a check that is not killed
rm -rf "${RF_MOCK:?}/badjq"; _fresh
# When
( zb_rf_call "$R_PLUGIN" ) >/dev/null 2>&1 || true
# Then — the turn goes on
assert_contains "[#2660/DSDEAD-1] a check that answers: the result is replaced" "$(cat "$RF_MOCK/answer")" "updatedToolOutput"
assert_eq "[#2660/DSDEAD-1] ...and the turn is not ended" "0" "$(grep -c '"continue"[[:space:]]*:[[:space:]]*false' "$RF_MOCK/answer" || true)"
# Cleanup
rm -f "$RF_MOCK/post.json" "$RF_MOCK/killed" "$RF_MOCK/killed-hooks"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
