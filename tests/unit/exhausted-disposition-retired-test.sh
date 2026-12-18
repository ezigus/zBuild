#!/usr/bin/env bash
# tests/unit/exhausted-disposition-retired-test.sh — SPEC-3 acceptance: no live
# prescriptive uses of `exhausted` as a disposition label survive issue #2222.
#
# ADR-021 §4 (2026-09-25, #2187) retired `exhausted` from the disposition set,
# replacing it with `out_of_turns` (turn budget hit) and `timed_out` (wall-clock
# hit).  Issue #2222 cleans up six non-functional sites that still named the word
# in a prescriptive — not explicitly historical — way.
#
# Six sites are checked below, one assertion per site:
#   1. core/pipeline/dispatch-rc.sh:166 comment
#   2. plugins/agent/review-lens/plugin.sh:379 comment
#   3. docs/wiki/plugins/review-report.md:137 prose (the page went with review-report, 2026-10-12)
#   4. the issue manifest's body (the file went with its scripts, 2026-11-29)
#   5. docs/adr/ADR-054-stages-and-plugins.md:163 rc=10 table row (annotated, not removed)
#   6. docs/adr/ADR-054-stages-and-plugins.md:163 retirement passage (annotated, not removed)
#
# Two R-4 acceptance-grep assertions follow the per-site checks:
#   (a) `disposition: exhausted` pattern — no un-annotated occurrence in codebase
#   (b) `→ exhausted` mapping pattern — no un-annotated occurrence in codebase
#
#   SPEC-3[code] (#2222): Every non-historical occurrence of `exhausted` as a
#     disposition label is removed or annotated with a dated backward-pointer note
#     so the R-4 acceptance grep finds it only in explicitly historical text.
#     tag: [#2222/SPEC-3]
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "exhausted disposition retired — SPEC-3 (#2222)"
setup_test_env "exhausted-disposition-retired"

DISPATCH_RC="$REPO_ROOT/core/pipeline/dispatch-rc.sh"
REVIEW_LENS="$REPO_ROOT/plugins/agent/review-lens/plugin.sh"

for _f in "$DISPATCH_RC" "$REVIEW_LENS"; do
    if [[ ! -f "$_f" ]]; then
        assert_fail "required file for SPEC-3 (#2222) check" "not found: $_f"
    fi
done

# ── Site 1: dispatch-rc.sh rc-table comment ──────────────────────────────────
# The comment at line 166 listed rc=10 scope_too_large as mapping to `exhausted`.
# After the fix it must say `out_of_turns (ADR-021 §4, #2187)` instead.
# Fails when the bare `→ exhausted` form is still present.
_dispatch_bare="$(grep -c 'scope_too_large.*→.*exhausted' "$DISPATCH_RC" 2>/dev/null || true)"
assert_eq "[#2222/SPEC-3] dispatch-rc.sh rc=10 comment does not map scope_too_large to bare exhausted (replaced with out_of_turns per §6a/#2187)" \
    "0" "$_dispatch_bare"
# The row kept telling a reader what to do (§6a's action for out_of_turns is
# retry) — until #1850 deleted the whole legacy rc table it sat in. Either the
# row is gone with its table, or it still says what to do.
_dispatch_row="$(grep -cE '^#[[:space:]]+10 scope_too_large' "$DISPATCH_RC" 2>/dev/null || true)"
_dispatch_action="$(grep -cE 'scope_too_large.*out_of_turns.*"retry' "$DISPATCH_RC" 2>/dev/null || true)"
if [[ "${_dispatch_row:-0}" -eq 0 ]]; then
    assert_pass "[#2222/SPEC-3] dispatch-rc.sh's legacy rc=10 row is gone with its table (#1850)"
else
    assert_gt "[#2222/SPEC-3] dispatch-rc.sh rc=10 row still says what to do (§6a: retry), not only where the rule lives" \
        "$_dispatch_action" "0"
fi

# ── Site 2: review-lens/plugin.sh degrade-path comment ───────────────────────
# The comment at line 379 described the degrade path as writing
# "disposition:exhausted".  After the fix it must name disposition:out_of_turns.
# The compound token `budget_exhausted` at line 382 is a reason/detail argument,
# not a disposition word, and does not match `disposition:exhausted`.
_lens_comment="$(grep -c 'disposition:exhausted' "$REVIEW_LENS" 2>/dev/null || true)"
assert_eq "[#2222/SPEC-3] review-lens/plugin.sh degrade-path comment does not name disposition:exhausted (renamed to out_of_turns)" \
    "0" "$_lens_comment"

# ── Site 3: review-report.md wiki prose — retired with review-report ─────────
assert_eq "[#2222/SPEC-3] the review-report wiki page is gone with its plugin" "absent" \
    "$([[ -e "$REPO_ROOT/docs/wiki/plugins/review-report.md" ]] && echo present || echo absent)"

# ── Site 4: the issue manifest — removed with the scripts that read it
# (2026-11-29, approved by the user); tests/unit/unused-workflows-retired-test.sh
# checks it is gone.

# ── Sites 5 and 6: the ADRs ──────────────────────────────────────────────────
# The ADRs once kept `exhausted` in tables and passages, each with a dated
# pointer marking it retired. They now say only what is true today (ADR-066 §1),
# so the word is not in them at all: the outcome list is ADR-054 §5's.
_adr_exh="$(grep -nwE 'exhausted' "$REPO_ROOT"/docs/adr/*.md 2>/dev/null || true)"
assert_eq "[#2222/SPEC-3] no ADR names exhausted as a word" "" "$_adr_exh"

# ── R-4 acceptance grep (a): disposition:exhausted — codebase-wide ───────────
# Searches core/, plugins/, scripts/, docs/, .github/, and config/ for any
# occurrence of `disposition: exhausted` (the assignment form) that is NOT on a
# line already carrying a backward-pointer annotation (#2187, retired, superseded,
# or out_of_turns).  Such a line is a non-historical prescriptive use that must
# not survive.  Compound tokens (_exhausted / exhausted_) are excluded because
# they are reason/detail strings, not disposition labels.
#
# [#2222/SPEC-3]
_r4_assign=0
while IFS= read -r _hit; do
    _line="${_hit#*:*:}"
    grep -qE '_exhausted|exhausted_' <<< "$_line" && continue
    grep -qE '#2187|retired|superseded|out_of_turns' <<< "$_line" && continue
    _r4_assign=$((_r4_assign + 1))
    printf 'UNACCEPTABLE (disposition:exhausted): %s\n' "$_hit" >&2
done < <(grep -rn 'disposition[[:space:]]*:[[:space:]]*exhausted' \
    "$REPO_ROOT/core" \
    "$REPO_ROOT/plugins" \
    "$REPO_ROOT/scripts" \
    "$REPO_ROOT/docs" \
    "$REPO_ROOT/.github" \
    "$REPO_ROOT/config" \
    2>/dev/null || true)
assert_eq "[#2222/SPEC-3] R-4 acceptance grep (a): no un-annotated disposition:exhausted assignment survives in the codebase" \
    "0" "$_r4_assign"

# ── R-4 acceptance grep (b): → exhausted mapping — codebase-wide ─────────────
# Searches the same directories for any `→ exhausted` disposition-mapping pattern
# (arrow notation used in comments and ADR tables) that is NOT on a line carrying
# a backward-pointer annotation.  An unannotated arrow mapping is a prescriptive
# statement that `exhausted` is a live disposition word.
#
# [#2222/SPEC-3]
_r4_arrow=0
while IFS= read -r _hit; do
    _line="${_hit#*:*:}"
    grep -qE '_exhausted|exhausted_' <<< "$_line" && continue
    grep -qE '#2187|retired|superseded|out_of_turns' <<< "$_line" && continue
    _r4_arrow=$((_r4_arrow + 1))
    printf 'UNACCEPTABLE (→ exhausted): %s\n' "$_hit" >&2
done < <(grep -rn '→[[:space:]]*exhausted' \
    "$REPO_ROOT/core" \
    "$REPO_ROOT/plugins" \
    "$REPO_ROOT/scripts" \
    "$REPO_ROOT/docs" \
    "$REPO_ROOT/.github" \
    "$REPO_ROOT/config" \
    2>/dev/null || true)
assert_eq "[#2222/SPEC-3] R-4 acceptance grep (b): no un-annotated → exhausted disposition mapping survives in the codebase" \
    "0" "$_r4_arrow"

# ── R-4 acceptance grep (c): shell-assignment forms — production code ─────────
# Checks core/, plugins/, and scripts/ for shell-assignment forms of the retired
# disposition: disposition="exhausted" (JSON/shell string) or set_disposition
# exhausted (function-call form).  These are distinct from the comment/prose forms
# above; any surviving un-annotated instance is a prescriptive disposition label.
# (lint-disposition-words.sh enforces this at CI; this assertion confirms it.)
#
# [#2222/SPEC-3]
_r4_shell=0
while IFS= read -r _hit; do
    _line="${_hit#*:*:}"
    grep -qE '_exhausted|exhausted_' <<< "$_line" && continue
    grep -qE '#2187|retired|superseded|out_of_turns' <<< "$_line" && continue
    _r4_shell=$((_r4_shell + 1))
    printf 'UNACCEPTABLE (shell-assignment exhausted): %s\n' "$_hit" >&2
done < <(grep -rn 'disposition[[:space:]]*=[[:space:]]*"exhausted"\|set_disposition[[:space:]]\+exhausted' \
    "$REPO_ROOT/core" \
    "$REPO_ROOT/plugins" \
    "$REPO_ROOT/scripts" \
    2>/dev/null || true)
assert_eq "[#2222/SPEC-3] R-4 acceptance grep (c): no un-annotated shell-assignment disposition=exhausted survives in production code" \
    "0" "$_r4_shell"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
