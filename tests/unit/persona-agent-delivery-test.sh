#!/usr/bin/env bash
# tests/unit/persona-agent-delivery-test.sh — every stage that calls a model
# runs as a persona, and the provider decides how the persona reaches the model
# (ADR-054, amended 2026-10-12).
#
# The persona is found the way ADR-054 §8/§5 says — the stage's pin, then the
# template default, else none (#2548); the target repository's
# .zbuild/plugins/persona/<id> before the install's — and delivered by the
# provider that calls the model: for Anthropic, `--agents <json> --agent <id>`.
# A provider that cannot take an agent gets the persona as its own first section
# of the prompt. No stage frames a persona itself.
#
#   PA1 [change]: the Anthropic provider turns a persona into --agents/--agent
#   PA2 [change]: a dispatched stage's model call carries --agent <its persona>,
#                 with that persona's perspective as the agent's prompt; the
#                 perspective is not in the prompt text
#   PA3 [change]: the stage's template pin picks the persona
#   PA4 [guard] : the target repository's own persona wins over the install's;
#                 with no persona of that id anywhere, none is used (#2548)
#   PA11 [change]: a call that runs with no persona does not show the last
#                 call's persona in its stage banner (#2548: with no generic
#                 persona, nothing else overwrites it)
#   PA5 [change]: a provider that cannot take an agent gets the persona as the
#                 prompt's first section, "## Who you are"
#   PA6 [guard] : a model call made outside any stage carries no agent
#   PA7 [change]: the model loop carries the agent on every call
#   PA8 [change]: a map's stage runs as the persona its stage file names,
#                 never one guessed from its name (ADR-054)
#   PA9 [change]: a stage's persona comes from its manifest, not code: the
#                 real design plugin's call runs as the persona its manifest
#                 names (tests/unit/manifest-call-persona-test.sh MP6 lists them)
#   PA10 [change]: the persona given to the provider has been through the
#                 scope redaction like every other model-bound text, before the
#                 prompt's own (its redaction.applied stays last before the call);
#                 with a scope manifest but no redaction to run, it is not sent
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

assert_not_contains() {
    if grep -qF -- "$3" <<< "$2" 2>/dev/null; then assert_fail "$1" "output unexpectedly has: $3"
    else assert_pass "$1"; fi
}

print_test_header "personas reach the model through the provider (ADR-054)"
setup_test_env "persona-agent-delivery"

export ZBUILD_MODELS_FILE="$REPO_ROOT/config/models.json"
export ZBUILD_EVENT_SCHEMA="$REPO_ROOT/config/event-schema.json"
export ZBUILD_RUN_ID="persona-agent-$$"
: > "$ZBUILD_EVENTS_JSONL"
unset ZBUILD_SCOPE_MANIFEST ZBUILD_STAGE_INPUTS 2>/dev/null || true

# A mock claude that records its arguments and the prompt it was given.
CAP="$TEST_TEMP_DIR/cap"; mkdir -p "$CAP"
cat > "$TEST_TEMP_DIR/bin/claude" <<MOCK
#!/usr/bin/env bash
n=\$(ls "$CAP" | /usr/bin/grep -c '^args-' || true); n=\$((n + 1))
printf '%s\n' "\$@" > "$CAP/args-\$n"
cat > "$CAP/prompt-\$n"
printf '%s\n' '{"type":"result","result":"done\nLOOP_COMPLETE","usage":{"input_tokens":1,"output_tokens":1}}'
MOCK
chmod +x "$TEST_TEMP_DIR/bin/claude"
_last() { local n; n="$(ls "$CAP" | /usr/bin/grep -c '^args-' || true)"; cat "$CAP/$1-$n" 2>/dev/null; }
_reset_cap() { rm -f "$CAP"/args-* "$CAP"/prompt-*; }
# The value that follows --agent in captured args, exactly (assert_contains
# would match each line of a two-line needle on its own).
_agent_of() { awk 'p { print; exit } $0 == "--agent" { p = 1 }' <<< "$1"; }

# A target repository with its own persona, and a dispatched agent stage.
TGT="$TEST_TEMP_DIR/target"; mkdir -p "$TGT/.zbuild/plugins/persona/architect"
cat > "$TGT/.zbuild/plugins/persona/architect/manifest.yaml" <<'EOF'
id: architect
name: Architect (this repository)
kind: persona
version: 0.1.0
summary: This repository's architect.
persona:
  role: a software architect
  perspective: "REPO-ARCHITECT-PERSPECTIVE: keep this repository's boundaries."
EOF
zb_test_stage_of "$TGT/.zbuild/plugins/persona/architect/manifest.yaml"
export ZBUILD_REPO_ROOT="$TGT"
PD="$TEST_TEMP_DIR/plugins/agent/pa-agent"; mkdir -p "$PD"
cat > "$PD/manifest.yaml" <<'EOF'
id: pa-agent
name: pa-agent
kind: agent
version: 0.1.0
hooks:
  run: x_run
calls:
  main: [read-files, edit-files]
outputs:
  - id: pa_agent_result
    path: ${artifact_dir}/pa-agent-output.json
    type: json
    required: true
    primary: true
EOF
zb_test_stage_of "$PD/manifest.yaml"
STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE/artifacts"
printf '{"schema_version":1}\n' > "$STATE/pipeline-state.json"

# shellcheck source=../../core/router/route.sh
source "$REPO_ROOT/core/router/route.sh"
# shellcheck source=../../scripts/lib/stage-prompt.sh
source "$REPO_ROOT/scripts/lib/stage-prompt.sh"
PROMPT="$(stage_prompt_compose_parts "$(printf '## What you own\nOWN\n## What you judge against\nJUDGE\n## What you must not do\nLIMITS\n')")"

# ─── PA1 ─────────────────────────────────────────────────────────────────────
print_test_section "PA1: the Anthropic provider's agent arguments"
_route_provider_load anthropic
mapfile -t _pa1 < <(provider_anthropic_persona_args "developer" "A developer." "PERSPECTIVE-TEXT" 2>/dev/null)
assert_eq "[PA1] --agents, its JSON, --agent, the name" "--agents|--agent|developer" \
    "${_pa1[0]:-}|${_pa1[2]:-}|${_pa1[3]:-}"
assert_eq "[PA1] the agent's prompt is the perspective" "PERSPECTIVE-TEXT" \
    "$(jq -r '.developer.prompt // empty' <<< "${_pa1[1]:-}" 2>/dev/null)"
assert_eq "[PA1] …with its description" "A developer." \
    "$(jq -r '.developer.description // empty' <<< "${_pa1[1]:-}" 2>/dev/null)"

# ─── PA2 / PA4: a stage call, its persona from the repository ────────────────
print_test_section "PA2/PA4: a dispatched stage runs as its persona"
_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=architect
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
_args="$(_last args)"
assert_eq "[PA2] the call names its agent" "architect" "$(_agent_of "$_args")"
_json="$(awk 'p { print; exit } $0 == "--agents" { p = 1 }' <<< "$_args")"
assert_contains "[PA4] the repository's own persona is the one used" \
    "$(jq -r '.architect.prompt // empty' <<< "$_json" 2>/dev/null)" "REPO-ARCHITECT-PERSPECTIVE"
assert_not_contains "[PA2] the perspective is not in the prompt text" "$(_last prompt)" "REPO-ARCHITECT-PERSPECTIVE"
_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=no-such-persona
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
assert_eq "[PA4] no persona of that id anywhere → none (#2548)" "" "$(_agent_of "$(_last args)")"
assert_eq "[PA4] ...and the model is still asked" "1" "$(ls "$CAP" | /usr/bin/grep -c '^args-' || true)"

# ─── PA3: the template pin ───────────────────────────────────────────────────
print_test_section "PA3: the stage's template pin picks the persona"
cat > "$TEST_TEMP_DIR/tpl.yaml" <<'EOF'
id: pa
flow:
  - pa-agent
pa-agent:
  persona: developer
EOF
_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent
  _TPL_SOURCE_FILE="$TEST_TEMP_DIR/tpl.yaml"
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
assert_eq "[PA3] the pinned persona is the agent" "developer" "$(_agent_of "$(_last args)")"

# ─── PA5: a provider that cannot take an agent ───────────────────────────────
print_test_section "PA5: no agent support → the persona is the prompt's first section"
_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=architect
  unset -f provider_anthropic_persona_args
  provider_anthropic_persona_args() { return 1; }
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
_p5="$(_last prompt)"
assert_not_contains "[PA5] no --agent is passed" "$(_last args)" "--agent"
assert_eq "[PA5] the prompt opens with Who you are" "## Who you are" "${_p5%%$'\n'*}"
assert_contains "[PA5] …holding the perspective" "$_p5" "REPO-ARCHITECT-PERSPECTIVE"
assert_contains "[PA5] …and the contract follows it" "$_p5" "## From the repo"

# ─── PA6: outside any stage ──────────────────────────────────────────────────
print_test_section "PA6: a call outside any stage"
_reset_cap
( unset ZBUILD_PLUGIN_DIR; route_to_model T2 "a plain task" >/dev/null 2>&1 )
assert_not_contains "[PA6] no agent outside a stage" "$(_last args)" "--agent"

# ─── PA7: the loop ───────────────────────────────────────────────────────────
print_test_section "PA7: every call of the loop runs as the persona"
_reset_cap
printf '%s\n' "$PROMPT" > "$TEST_TEMP_DIR/loop-prompt.txt"
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=architect
  route_to_model_loop T2 "$TEST_TEMP_DIR/loop-prompt.txt" "$TGT" >/dev/null 2>&1 )
assert_eq "[PA7] the loop's call names the agent" "architect" "$(_agent_of "$(cat "$CAP"/args-1 2>/dev/null)")"

# ─── PA8: a map's stage runs as the persona its stage file names ────────────
print_test_section "PA8: a map's stage runs as its stage file's persona"
mkdir -p "$TGT/.zbuild/plugins/persona/security"
cat > "$TGT/.zbuild/plugins/persona/security/manifest.yaml" <<'EOF'
id: security
name: Security (this repository)
kind: persona
version: 0.1.0
summary: This repository's security reviewer.
persona:
  role: a security engineer
  perspective: "REPO-SECURITY-PERSPECTIVE: look for the hostile input."
EOF
zb_test_stage_of "$TGT/.zbuild/plugins/persona/security/manifest.yaml"
# Two stages that run pa-agent's code (ADR-054): sec names a persona, architect
# none (a name like a persona's is no persona).
sed 's/^id: pa-agent$/id: sec/' "$ZBUILD_STAGES_ROOT/pa-agent.yaml" > "$ZBUILD_STAGES_ROOT/sec.yaml"
printf 'personas:\n  main: security\n' >> "$ZBUILD_STAGES_ROOT/sec.yaml"
sed 's/^id: pa-agent$/id: architect/' "$ZBUILD_STAGES_ROOT/pa-agent.yaml" > "$ZBUILD_STAGES_ROOT/architect.yaml"
cat > "$TEST_TEMP_DIR/tpl-map.yaml" <<'EOF'
id: pa-map
flow:
  - pa-group
pa-group:
  type: map
  elements:
    - sec
    - architect
EOF
_pa8() {
    _reset_cap
    ( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE="$1"
      _TPL_SOURCE_FILE="$TEST_TEMP_DIR/tpl-map.yaml"
      route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
    _agent_of "$(_last args)"
}
assert_eq "[PA8] a stage runs as the persona its stage file names" "security" "$(_pa8 sec)"
assert_eq "[PA8] a stage named like a persona but naming none runs with none (#2548)" "" "$(_pa8 architect)"
assert_eq "[PA8] ...and the model is still asked" "1" "$(ls "$CAP" | /usr/bin/grep -c '^args-' || true)"

# ─── PA9: the manifest names the persona ────────────────────────────────────
print_test_section "PA9: the real design plugin's call runs as its manifest's persona"
_reset_cap
( export ZBUILD_PLUGIN_DIR="$REPO_ROOT/plugins/agent/design" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=design
  unset _TPL_SOURCE_FILE
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
assert_eq "[PA9] design's main call runs as architect" "architect" "$(_agent_of "$(_last args)")"

# ─── PA10: the agent's prompt is redacted ────────────────────────────────────
print_test_section "PA10: the persona passes through the scope redaction"
_reset_cap
printf 'scope\n' > "$TEST_TEMP_DIR/scope-manifest.txt"
: > "$TEST_TEMP_DIR/redaction-order"
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=architect ZBUILD_SCOPE_MANIFEST="$TEST_TEMP_DIR/scope-manifest.txt"
  apply_scope_redaction() {
      sed 's/REPO-ARCHITECT-PERSPECTIVE/[REDACTED]/g' "$1" > "$2"
      { head -c 20 "$1" | tr '\n' ' '; printf '\n'; } >> "$TEST_TEMP_DIR/redaction-order"
  }
  route_to_model T2 "$PROMPT" >/dev/null 2>&1 )
_json10="$(awk 'p { print; exit } $0 == "--agents" { p = 1 }' <<< "$(_last args)")"
_p10="$(jq -r '.architect.prompt // empty' <<< "$_json10" 2>/dev/null)"
assert_contains "[PA10] the agent's prompt is the redacted text" "$_p10" "[REDACTED]"
assert_not_contains "[PA10] the unredacted perspective is not sent" "$_p10" "REPO-ARCHITECT-PERSPECTIVE"
assert_contains "[PA10] the prompt's own redaction runs last" \
    "$(tail -n1 "$TEST_TEMP_DIR/redaction-order")" "## From the repo"

_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=architect ZBUILD_SCOPE_MANIFEST="$TEST_TEMP_DIR/scope-manifest.txt"
  _route_persona_prepare
  unset -f apply_scope_redaction
  _route_persona_redact "$ZBUILD_SCOPE_MANIFEST" "" 0
  printf '%s\n' "${_ROUTE_PERSONA_ARGS[@]+"${_ROUTE_PERSONA_ARGS[@]}"}" > "$CAP/args-1" )
assert_not_contains "[PA10] a persona that cannot be redacted is not sent" "$(cat "$CAP/args-1" 2>/dev/null)" "--agent"

# ─── PA11: the banner names only this call's persona ────────────────────────
print_test_section "PA11: a call with no persona shows none"
_pa11="$( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent
    export ZBUILD_PA_AGENT_PERSONA=architect; _route_persona_prepare
    printf '%s|' "${ZBUILD_STAGE_IO_PERSONA:-}"
    export ZBUILD_PA_AGENT_PERSONA=no-such-persona ZBUILD_ROUTE_CALL=other; _route_persona_prepare
    printf '%s' "${ZBUILD_STAGE_IO_PERSONA:-}" )"
assert_eq "[PA11] the first call shows its persona, the second none" "architect|" "$_pa11"

# ─── PA12: the router redacts every call, whatever came before (ADR-004 §1) ──
print_test_section "PA12: a stage whose last event is redaction.applied is still redacted"
mkdir -p "$TGT/.zbuild/plugins/persona/pa-leaky"
cat > "$TGT/.zbuild/plugins/persona/pa-leaky/manifest.yaml" <<'EOF'
id: pa-leaky
name: Leaky
kind: persona
version: 0.1.0
summary: A persona that names a private file.
persona:
  role: a reviewer
  perspective: "Always read server.pem first."
EOF
zb_test_stage_of "$TGT/.zbuild/plugins/persona/pa-leaky/manifest.yaml"
_reset_cap
# Another part of the engine redacted something for this stage just before
# (stage-stop-word.sh, a lens's own context pass): its event is the stage's last.
printf 'stop word\n' > "$TEST_TEMP_DIR/pa12-in"
( export ZBUILD_CURRENT_STAGE=pa-agent
  apply_scope_redaction "$TEST_TEMP_DIR/pa12-in" "$TEST_TEMP_DIR/pa12-out" "" "" 0 >/dev/null 2>&1 )
assert_eq "[PA12] (setup) the stage's last event is a redaction.applied" "redaction.applied" \
    "$(jq -r 'select(.stage == "pa-agent") | .type' "$ZBUILD_EVENTS_JSONL" | tail -n 1)" # sigpipe-ok: tail reads all
_p12="$(stage_prompt_compose_parts "$(printf '## What you own\nOpen config/.env first.\n## What you judge against\nJUDGE\n## What you must not do\nLIMITS\n')")"
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         ZBUILD_PA_AGENT_PERSONA=pa-leaky
  unset ZBUILD_SCOPE_MANIFEST
  route_to_model T2 "$_p12" >/dev/null 2>&1 )
assert_not_contains "[PA12] the prompt reaches the model redacted" "$(_last prompt)" "config/.env"
_p12a="$(jq -r '."pa-leaky".prompt // empty' <<< "$(awk 'p { print; exit } $0 == "--agents" { p = 1 }' <<< "$(_last args)")" 2>/dev/null)"
assert_contains "[PA12] (guard) the persona was sent" "$_p12a" "Always read"
assert_not_contains "[PA12] ...redacted, with no scope manifest" "$_p12a" "server.pem"

# PA13: when the redaction itself fails, the loop sends nothing (ADR-004 §1).
# The failure is the redaction's own awk failing (an I/O error); every other
# awk runs for real.
_REAL_AWK="$(command -v awk)"; mkdir -p "$TEST_TEMP_DIR/pa13-bin"
cat > "$TEST_TEMP_DIR/pa13-bin/awk" <<AWK
#!/usr/bin/env bash
[[ "\$*" == *"redacted + 0"* ]] && exit 2
exec "$_REAL_AWK" "\$@"
AWK
chmod +x "$TEST_TEMP_DIR/pa13-bin/awk"
_reset_cap
( export ZBUILD_PLUGIN_DIR="$PD" ZBUILD_STATE_DIR="$STATE" ZBUILD_CURRENT_STAGE=pa-agent \
         PATH="$TEST_TEMP_DIR/pa13-bin:$PATH"
  route_to_model_loop T2 "$TEST_TEMP_DIR/loop-prompt.txt" "$TGT" >/dev/null 2>&1 )
assert_eq "[PA13] a prompt the loop could not redact is never sent" "" "$(_last prompt)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
