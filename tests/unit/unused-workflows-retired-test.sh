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
#        removed file or command (history — ADRs, audits, the changelog — may).
#   UW4: no ADR describes the deferred-work tracker: its ADR was removed, so
#        nothing reads it as live.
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
    "$(grep -cE '^ +(manifest|deferred)( |$)' <<< "$_help" || true)"

print_test_section "UW3: nothing current names a removed file or command"
# One pass over the tree (tracked and untracked files) for every name. A tree
# that is not the top of its own checkout (the test stage's copy when it could
# not be given a git of its own, #2605) is searched as plain files, every one:
# another checkout's .gitignore must not hide it (stricter, never looser).
_names=(manifest-sync deferred-tracker deferred-backfill generate-issues gh-automation
    keepers-manifest deferred-scanned-prs orphan-prs workflows/claude.yml
    'zbuild deferred' 'zbuild manifest')
_args=(); for _n in "${_names[@]}"; do _args+=(-e "$_n"); done
_where=(--no-index)
[[ "$(git -C "$REPO_ROOT" rev-parse --show-toplevel 2>/dev/null)" == "$(cd "$REPO_ROOT" && pwd -P)" ]] \
    && _where=(--untracked)
_rc=0
_hits="$(cd "$REPO_ROOT" && git grep -lF "${_where[@]}" "${_args[@]}" -- scripts core plugins tests config \
    .github .zbuild install.sh package.json README.md CLAUDE.md docs/ARCHITECTURE.md docs/KEEPERS.md \
    docs/wiki ':!tests/unit/unused-workflows-retired-test.sh' 2>&1)" || _rc=$?
assert_eq "[UW3] the search itself ran (git grep answered found or not found)" "yes" \
    "$([[ "$_rc" == 0 || "$_rc" == 1 ]] && echo yes || echo "no: rc $_rc: $_hits")"
# Any output is a hit or an error (an unreadable file still answers "not found").
assert_eq "[UW3] no script, test, workflow, config, prompt or current doc names a removed file or command" "" "$_hits"

print_test_section "UW4: no ADR describes the deferred tracker"
_dt="$(grep -liE 'deferred[- ]tracker|deferred-work tracker' "$REPO_ROOT"/docs/adr/*.md 2>/dev/null || true)"
assert_eq "[UW4] no ADR describes the deferred tracker as live" "" "$_dt"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
