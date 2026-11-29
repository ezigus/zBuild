#!/usr/bin/env bash
# tests/unit/unused-workflows-retired-test.sh — the workflows nobody uses are gone,
# and so is the code that only they ran (2026-11-29, decided by the user).
#
#   UW1: the files are gone — the manifest-sync, deferred-tracker and claude
#        workflows; the scripts they ran (manifest-sync, deferred-tracker,
#        deferred-backfill, generate-issues) and the library only those used
#        (gh-automation.sh); the keepers manifest and the logs the scripts kept.
#   UW2: `zbuild manifest` and `zbuild deferred` are unknown commands, and
#        `zbuild --help` names neither.
#   UW3: nothing that runs or that a maintainer reads as current names a
#        removed file (history — ADRs, audits, the changelog — may).
#   UW4: ADR-020 (the deferred-work tracker) is Deprecated, so it is not live.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "unused workflows retired"
setup_test_env "unused-workflows-retired"

_GONE=(
    .github/workflows/manifest-sync.yml
    .github/workflows/deferred-tracker.yml
    .github/workflows/claude.yml
    scripts/manifest-sync.sh
    scripts/deferred-tracker.sh
    scripts/deferred-backfill.sh
    scripts/generate-issues.sh
    scripts/lib/gh-automation.sh
    .github/issues/keepers-manifest.yaml
    .github/issues/deferred-scanned-prs.md
    .github/issues/orphan-prs.md
)

print_test_section "UW1: the files are gone"
for _f in "${_GONE[@]}"; do
    assert_eq "[UW1] $_f is gone" "gone" "$([[ -e "$REPO_ROOT/$_f" ]] && echo present || echo gone)"
done

print_test_section "UW2: the commands are gone"
for _c in manifest deferred; do
    _out="$(bash "$REPO_ROOT/scripts/zbuild" "$_c" --help 2>&1)"; _rc=$?
    assert_eq "[UW2] zbuild $_c is an unknown command (rc 2)" "2" "$_rc"
    assert_contains "[UW2] ...saying so" "$_out" "Unknown command"
done
_help="$(bash "$REPO_ROOT/scripts/zbuild" --help 2>&1)"
assert_eq "[UW2] zbuild --help lists no manifest or deferred command" "0" \
    "$(grep -cE '^ +(manifest|deferred) <sub>' <<< "$_help" || true)"

print_test_section "UW3: nothing current names a removed file"
_names=(manifest-sync deferred-tracker deferred-backfill generate-issues gh-automation
    keepers-manifest deferred-scanned-prs orphan-prs workflows/claude.yml)
_hits=""
for _n in "${_names[@]}"; do
    _h="$(grep -rlF -- "$_n" "$REPO_ROOT/scripts" "$REPO_ROOT/core" "$REPO_ROOT/plugins" \
        "$REPO_ROOT/tests" "$REPO_ROOT/config" "$REPO_ROOT/.github" "$REPO_ROOT/install.sh" \
        "$REPO_ROOT/CLAUDE.md" "$REPO_ROOT/docs/ARCHITECTURE.md" "$REPO_ROOT/docs/KEEPERS.md" \
        "$REPO_ROOT/docs/wiki" 2>/dev/null || true)"
    _h="$(grep -vF -- "tests/unit/unused-workflows-retired-test.sh" <<< "$_h" || true)"
    [[ -n "$_h" ]] && _hits+="$_n: ${_h//$'\n'/ }"$'\n'
done
assert_eq "[UW3] no script, test, workflow, config or current doc names a removed file" "" "$_hits"

print_test_section "UW4: ADR-020 is not live"
_st="$(grep -m1 '^\*\*Status:\*\*' "$REPO_ROOT/docs/adr/ADR-020-deferred-tracker.md" 2>/dev/null || true)"
assert_contains "[UW4] ADR-020 (deferred tracker) is Deprecated" "$_st" "Deprecated"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
