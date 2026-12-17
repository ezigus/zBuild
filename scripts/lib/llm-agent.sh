#!/usr/bin/env bash
# scripts/lib/llm-agent.sh — what a model stage shares around its call (ADR-028,
# superseded by ADR-077 for the reply): the router rc classifier. A model replies in plain lines, read into its stage's
# records (record-reply.sh); there is no JSON envelope to render or parse
# (#2681).

if [[ "${_ZBUILD_LLM_AGENT_LOADED:-}" == "1" ]]; then
    return 0
fi
_ZBUILD_LLM_AGENT_LOADED=1

# Source the rc classifier from PR #788 (idempotent).
_LLM_AGENT_LIB_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./router-rc-classify.sh
source "$_LLM_AGENT_LIB_DIR/router-rc-classify.sh"
# shellcheck source=./helpers.sh
[[ -z "${_ZBUILD_HELPERS_LOADED:-}" ]] && source "$_LLM_AGENT_LIB_DIR/helpers.sh"

# ─── _llm_router_classify ───────────────────────────────────────────────────
# Thin re-export of _router_rc_classify from PR #788 for naming consistency
# with the rest of the framework.
_llm_router_classify() {
    _router_rc_classify "$@"
}
