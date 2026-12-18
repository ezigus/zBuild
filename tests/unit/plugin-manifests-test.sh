#!/usr/bin/env bash
# tests/unit/plugin-manifests-test.sh — every plugin manifest is standard YAML,
# and a plugin is kind: agent exactly when it calls a model (ADR-054).
#
# K1  every manifest parses as standard YAML (yq), so any reader can read it
# K2  kind: agent exactly when the manifest requires the router; a plugin that
#     calls no model is kind: tool (plugin-route-source-guard-test.sh ties the
#     router declaration to the real calls)
# K3  the K2 check is not inert: an agent with no router, and a tool with one,
#     are both named
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "plugin manifests: standard YAML, and kind: agent means a model call"
setup_test_env "plugin-manifests"

# _kind_mismatch <manifest>… — each manifest whose kind does not match whether
# it requires the router, one per line.
_kind_mismatch() {
    local m k r
    for m in "$@"; do
        k="$(yq -r '.kind // ""' "$m" 2>/dev/null)" || continue
        [[ "$k" == agent || "$k" == tool ]] || continue
        r="$(yq -r '[.requires.core // [] | .[] | select(. == "router")] | length' "$m" 2>/dev/null)"
        if [[ "$k" == agent && "$r" == 0 ]] || [[ "$k" == tool && "$r" != 0 ]]; then
            printf '%s\n' "${m#"$REPO_ROOT"/}"
        fi
    done
}

_bad=""
for _m in "$REPO_ROOT"/plugins/*/*/manifest.yaml; do
    yq '.' "$_m" >/dev/null 2>&1 || _bad+="${_m#"$REPO_ROOT"/} "
done
assert_eq "[K1] every plugin manifest parses as standard YAML" "" "$_bad"

assert_eq "[K2] a plugin is kind: agent exactly when it requires the router" "" \
    "$(_kind_mismatch "$REPO_ROOT"/plugins/*/*/manifest.yaml)"

_F="$TEST_TEMP_DIR/k3"; mkdir -p "$_F"
printf 'id: a\nkind: agent\nrequires:\n  core: [redaction]\n' > "$_F/agent.yaml"
printf 'id: t\nkind: tool\nrequires:\n  core: [router]\n' > "$_F/tool.yaml"
printf 'id: ok\nkind: tool\nrequires:\n  core: [state]\n' > "$_F/ok.yaml"
REPO_ROOT_SAVED="$REPO_ROOT"; REPO_ROOT="$_F"
assert_eq "[K3] an agent with no router and a tool with one are both named" \
    "$(printf 'agent.yaml\ntool.yaml')" "$(_kind_mismatch "$_F/agent.yaml" "$_F/tool.yaml" "$_F/ok.yaml")"
REPO_ROOT="$REPO_ROOT_SAVED"

print_test_results
