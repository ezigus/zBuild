#!/usr/bin/env bash
# tests/lib/read-fence-fixture.sh — a model call's read hooks as the router
# wires them (#2660): a stand-in claude keeps the settings the router gives the
# call and runs the hooks named there, as the CLI does. No hook flag is written
# by hand.
#
#   zb_rf_setup            — after setup_test_env: a repository with a base
#                            commit (RF_R), a stage scratch (RF_SCRATCH), a
#                            folder outside every place (RF_OUT), route.sh
#   zb_rf_plugin <name> <words>      → a plugin dir whose main call has <words>
#   zb_rf_call <plugin dir>          — one route_to_model call (rc, stderr kept
#                                      in RF_MOCK/stderr)
#   zb_rf_loop <plugin dir>          — the same, one route_to_model_loop call
#   zb_rf_pre <plugin dir>           → the call's PreToolUse hook command
#   zb_rf_ask <command> <tool> <input json> → the hook's answer
#   zb_rf_mask_log <settings file>   → the record its PostToolUse hook names
#
# The stand-in reads, from RF_MOCK: read-path (ask the PreToolUse hook to Read
# it; the answer goes to decision-N), post.json (a PostToolUse input for the
# settings' matching hooks; the answer goes to answer), badjq/ (put before PATH
# for those hooks), after.jsonl (tool calls, one {tool_name, tool_input} a line,
# asked of the PreToolUse hook after the PostToolUse one, in the same call; the
# answers go to after-1, after-2, …), during.sh (run after those, before the
# call ends, with ZB_RF_SETTINGS naming the call's settings), rc (the call's
# exit code). The call's reply is kept in RF_MOCK/stdout.
#
# Sourced by tests: no set -euo pipefail.

[[ -n "${_ZB_TEST_READ_FENCE_LOADED:-}" ]] && return 0
_ZB_TEST_READ_FENCE_LOADED=1
_ZB_RF_ROOT="$(cd "${BASH_SOURCE[0]%/*}/../.." 2>/dev/null && pwd)"

zb_rf_setup() {
    local t; t="$(cd "$TEST_TEMP_DIR" && pwd -P)"
    RF_T="$t" RF_R="$t/repo" RF_SCRATCH="$t/scratch" RF_OUT="$t/elsewhere" RF_MOCK="$t/mock"
    export ZBUILD_MODELS_FILE="$_ZB_RF_ROOT/config/models.json"
    export ZBUILD_EVENTS_DIR="$t/events" ZBUILD_EVENTS_JSONL="$t/events/events.jsonl"
    export ZBUILD_EVENT_SCHEMA="$_ZB_RF_ROOT/config/event-schema.json"
    export ZBUILD_STAGE_SCRATCH="$RF_SCRATCH" ZBUILD_REPO_ROOT="$RF_R" HOME="$t/home"
    export ZBUILD_SCOPE_OVERRIDE=1
    unset GH_TOKEN GITHUB_TOKEN ZBUILD_STATE_DIR
    mkdir -p "$ZBUILD_EVENTS_DIR" "$RF_SCRATCH" "$RF_OUT" "$RF_MOCK" "$HOME/.zbuild" "$HOME/.config/gh" \
        "$RF_R/scripts" "$RF_R/tests/unit" "$RF_R/plugins/agent/x/tests"
    echo -n "bootstrap" > "$HOME/.zbuild/scope-override-token"
    echo "host: x" > "$HOME/.config/gh/hosts.yml"
    echo "outside" > "$RF_OUT/file.txt"
    (
        cd "$RF_R" || exit 1
        git init -q -b main
        git config user.email t@t; git config user.name t
        echo 'old() { :; }' > scripts/a.sh
        echo 'echo t' > tests/unit/a-test.sh
        echo 'echo t' > plugins/agent/x/tests/b-test.sh
        git add -A; git commit -qm base
        git checkout -qb feature
        echo 'new() { :; }' > scripts/a.sh
        git commit -qam change
    )
    cat > "$TEST_TEMP_DIR/bin/claude" <<MOCK
#!/usr/bin/env bash
m="$RF_MOCK"
MOCK
    cat >> "$TEST_TEMP_DIR/bin/claude" <<'MOCK'
n=$(( $(cat "$m/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$m/calls"
cat > "$m/prompt-$n"
s=""; p=""
for a in "$@"; do [[ "$p" == --settings ]] && s="$a"; p="$a"; done
cp "$s" "$m/settings.json" 2>/dev/null
_hooks() {  # <event> <tool> → the commands of the settings' matching hooks
    jq -r --arg e "$1" --arg t "$2" '.hooks[$e] // [] | .[]
        | select(.matcher as $mm | $mm == "*" or ($t | test("^(" + $mm + ")$"))) | .hooks[].command' "$s"
}
if [[ -f "$m/read-path" ]]; then
    cmd="$(_hooks PreToolUse Read)"
    jq -cn --arg f "$(cat "$m/read-path")" --arg c "$PWD" '{tool_name:"Read", tool_input:{file_path:$f}, cwd:$c}' \
        | eval "${cmd:-cat >/dev/null}" > "$m/decision-$n"
fi
if [[ -f "$m/post.json" ]]; then
    t="$(jq -r .tool_name "$m/post.json")"
    cmd="$(_hooks PostToolUse "$t")"
    : > "$m/answer"
    if [[ -n "$cmd" ]]; then
        ( [[ -d "$m/badjq" ]] && PATH="$m/badjq:$PATH"; eval "$cmd" < "$m/post.json" ) > "$m/answer"
    fi
fi
if [[ -f "$m/after.jsonl" ]]; then
    i=0
    while IFS= read -r line; do
        i=$(( i + 1 ))
        cmd="$(_hooks PreToolUse "$(jq -r .tool_name <<< "$line")")"
        jq -c --arg c "$PWD" '. + {cwd:$c}' <<< "$line" | eval "${cmd:-cat >/dev/null}" > "$m/after-$i"
    done < "$m/after.jsonl"
fi
if [[ -f "$m/during.sh" ]]; then
    ZB_RF_SETTINGS="$s" bash "$m/during.sh"
fi
rc="$(cat "$m/rc" 2>/dev/null || echo 0)"
(( rc )) && exit "$rc"
jq -cn '{type:"result", subtype:"success", is_error:false, result:"OK\nLOOP_COMPLETE", usage:{input_tokens:1, output_tokens:1}}'
MOCK
    chmod +x "$TEST_TEMP_DIR/bin/claude"
    # shellcheck source=../../core/router/route.sh
    source "$_ZB_RF_ROOT/core/router/route.sh"
    # shellcheck source=../../scripts/lib/stage-prompt.sh
    declare -F stage_notes_path_v >/dev/null 2>&1 || source "$_ZB_RF_ROOT/scripts/lib/stage-prompt.sh"
}

zb_rf_plugin() {
    local dir="$TEST_TEMP_DIR/plugins/agent/$1"
    mkdir -p "$dir"
    printf 'id: %s\nname: Fixture\nkind: agent\nversion: 0.0.1\nsummary: fixture\nhooks:\n  run: f_run\nrequires:\n  core:\n    - redaction\nconfig:\n  tier_default: T2\ncalls:\n  main: [%s]\n' \
        "$1" "$2" > "$dir/manifest.yaml"
    zb_test_stage_of "$dir/manifest.yaml"
    printf '%s' "$dir"
}

zb_rf_call() {
    rm -f "$RF_MOCK/settings.json"
    ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_PLUGIN_DIR="$1" ZBUILD_CURRENT_STAGE="${1##*/}" \
        route_to_model T1 "ping" --skip-precondition >"$RF_MOCK/stdout" 2>"$RF_MOCK/stderr"
}

# No ZBUILD_PLUGIN_DIR: the call's words come from its stage file, and the
# one-line prompt is not held to a dispatched stage's contract order.
zb_rf_loop() {
    rm -f "$RF_MOCK/settings.json"
    echo ping > "$RF_T/loop-prompt"
    ( unset ZBUILD_PLUGIN_DIR; ZBUILD_ROUTER_TIMEOUT=600 ZBUILD_CURRENT_STAGE="${1##*/}" \
        route_to_model_loop T1 "$RF_T/loop-prompt" "$RF_R" >/dev/null 2>"$RF_MOCK/stderr" )
}

zb_rf_pre() {
    ( zb_rf_call "$1" ) || true
    jq -r '.hooks.PreToolUse[0].hooks[0].command // "<none>"' "$RF_MOCK/settings.json" 2>/dev/null || echo "<no call>"
}

zb_rf_mask_log() {
    local c; c="$(jq -r '.hooks.PostToolUse[0].hooks[0].command // ""' "$1" 2>/dev/null)"
    [[ "$c" == *"--mask-reads "* ]] || return 0
    c="${c#*--mask-reads }"; printf '%s' "${c%%[[:space:];|&)]*}"
}

zb_rf_ask() {
    # No hook command is no answer: never read as "allow".
    [[ "$1" == *tool-hook.sh* ]] || { printf '{"hookSpecificOutput":{"permissionDecision":"no-hook"}}\n'; return 0; }
    jq -cn --arg t "$2" --argjson i "$3" --arg c "$RF_R" '{tool_name:$t, tool_input:$i, cwd:$c}' | ( cd "$RF_R" && eval "$1" )
}
