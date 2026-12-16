#!/usr/bin/env bash
# tests/unit/numbered-findings-test.sh — each check writes its findings as
# records (#2271; ADR-077: numbered data.findings retired, audit D-2).
#
# Why: every stage will answer every finding it receives (`done` / `nothing to
# do`), and only the stage that opened a finding can close it (`satisfied`).
# That needs findings to be separate items with a stable reference. Today a
# check's findings reach later stages as one block of text, so one acceptance-
# gate report holding a design-owned problem and a test-author-owned one could
# only be answered as a whole. Identity comes from where the finding already
# lives (Eric, 2026-10-04): the stage's result, item n — "acceptance-gate
# finding 2".
#
# (N1, N3 retired, audit D-2: findings are records; a later stage is shown
#  each by its id — stage-router-test.sh SR1.)
# N5 [change] every check in the default design and build loops writes its
#             findings as records (zb_rec_apply, zb_rec_new_v)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "each check lists its findings as numbered items (#2271)"
setup_test_env "numbered-findings"

print_test_section "N5: every check writes its findings as records"
_missing=""
for _p in plugins/agent/design plugins/agent/test-author \
          plugins/tool/test plugins/agent/issue-acceptance; do
    _hit=0
    for _f in "$REPO_ROOT/$_p"/*.sh "$REPO_ROOT/$_p"/lib/*.sh; do
        [[ -f "$_f" ]] && grep -qE 'zb_rec_apply|zb_rec_new_v' "$_f" && { _hit=1; break; }
    done
    [[ $_hit -eq 1 ]] || _missing+="$_p "
done
assert_eq "[N5] every check writes its findings as records" "" "$_missing"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
