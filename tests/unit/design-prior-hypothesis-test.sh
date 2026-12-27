#!/usr/bin/env bash
# design-prior-hypothesis-test.sh — a carried-forward design is a hypothesis
# the design stage re-checks against the tree as it is NOW (#2172).
#
# #1841 (2026-09-21): the design was refined for weeks from a prior design that
# cited ADR-054's per-stage cleanup hook. ADR-059 had retired that hook and the
# repo's guard tests enforce it. The prompt said "refine, do not recreate", no
# stage told the design its premise had moved, and the failure had no path back
# to the one stage that could change the contract.
#
# SPEC-1[change]: the design result records WHEN and against WHICH commit it was authored
#   (data.authored_at ISO-8601, data.authored_at_commit)
# SPEC-2[change]: design's latest design (its records: #2678) is carried as
#   YOUR DESIGN, with the instruction to re-check every part against the code as
#   it is NOW. What moved since design last ran — files and the issue text — is
#   the engine's, under Records (ADR-067 §2; stage-prompt-contract-test
#   P4), not design's own block.
# SPEC-3[change]: the prompt no longer says "refine, do not recreate"
# SPEC-6[change] (#2525, ADR-069 §3): every part design keeps is checked against
#   the issue's requirements as they are NOW, and what no longer holds is
#   changed. On #1805, DSFSTG-1 (2026-11-02) said --from-stage alone works; R4a
#   (2026-11-10) said it needs --resume; design added DSFSTG-4 and kept
#   DSFSTG-1, and the two contradicted.
# SPEC-5[change]: one wording whichever try or run wrote it — a rerun of an issue
#   continues it (ADR-067 §1): no "earlier in this run", no "previous attempt", no
#   "earlier run" label
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
export REPO_ROOT
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
print_test_header "design: the prior design is a hypothesis, re-checked against the tree (#2172)"
setup_test_env "design-prior-hypothesis"
# shellcheck source=../lib/design-records-fixture.sh
source "$REPO_ROOT/tests/lib/design-records-fixture.sh"
export ZBUILD_RUN_ID="design-prior-hypothesis" ZBUILD_STAGE_TRY=1
# shellcheck source=../../plugins/agent/design/plugin.sh
source "$REPO_ROOT/plugins/agent/design/plugin.sh"
# ADR-054: the stage this plugin runs as, whose stage file it reads.
export ZBUILD_CURRENT_STAGE=design

# The design call: it answers with a decision, its prompt kept.
route_to_model() { printf '%s' "$2" > "$TEST_TEMP_DIR/prompt.txt"; printf 'DSDECI: proposed — keep foo.sh as it is\ntype: decision\n'; return 0; }
apply_scope_redaction() { cp "$1" "$2"; return 0; }
_route_loop_close_final_banner() { return 0; }

# A fixture repo with history: an old ADR, then (later) a superseding ADR and a
# change to a scope file.
FIX="$TEST_TEMP_DIR/fix"; mkdir -p "$FIX/docs/adr" "$FIX/state/artifacts"
git -C "$FIX" init -q; git -C "$FIX" config user.email t@t; git -C "$FIX" config user.name t
printf '# ADR-054 — cleanup hooks\n\n**Status:** Accepted\n\nStages declare a cleanup hook.\n' > "$FIX/docs/adr/ADR-054-cleanup-hooks.md"
printf 'old\n' > "$FIX/foo.sh"
GIT_AUTHOR_DATE="2026-08-01T10:00:00Z" GIT_COMMITTER_DATE="2026-08-01T10:00:00Z" git -C "$FIX" -c commit.gpgsign=false commit -qam "adr-001 + foo" 2>/dev/null || { git -C "$FIX" add -A; GIT_AUTHOR_DATE="2026-08-01T10:00:00Z" GIT_COMMITTER_DATE="2026-08-01T10:00:00Z" git -C "$FIX" commit -qm "adr-001 + foo"; }
OLD_SHA="$(git -C "$FIX" rev-parse HEAD)"
printf '# ADR-002 — the engine reclaims\n\n**Status:** Accepted\n**Supersedes:** ADR-054 per-stage cleanup hooks\n\nNo stage declares a cleanup hook.\n' > "$FIX/docs/adr/ADR-002-engine-reclaims.md"
printf 'new\n' > "$FIX/foo.sh"
git -C "$FIX" add -A; GIT_AUTHOR_DATE="2026-09-15T10:00:00Z" GIT_COMMITTER_DATE="2026-09-15T10:00:00Z" git -C "$FIX" commit -qm "adr-002 supersedes; foo changed"
export ZBUILD_REPO_ROOT="$FIX"
AD="$FIX/state/artifacts"
printf 'scope: all\n' > "$FIX/state/scope-manifest.md"

print_test_section "SPEC-1: the result is stamped with when and against what it was authored"
( cd "$FIX" && _design_stage_run_inner "$FIX/state/scope-manifest.md" "$AD" >/dev/null 2>&1 ) || true
_at="$(jq -r '.data.authored_at // empty' "$AD/design-output.json" 2>/dev/null)"
_sha="$(jq -r '.data.authored_at_commit // empty' "$AD/design-output.json" 2>/dev/null)"
if [[ "$_at" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]]; then
    assert_pass "[SPEC-1] design-output.json data.authored_at is an ISO-8601 UTC timestamp"
else
    assert_fail "[SPEC-1] design-output.json data.authored_at is an ISO-8601 UTC timestamp" "got: '$_at'"
fi
assert_eq "[SPEC-1] data.authored_at_commit is the repo HEAD at authoring" "$(git -C "$FIX" rev-parse HEAD)" "$_sha"

print_test_section "SPEC-2/3/5: design refines its latest design, whichever run wrote it"
for _case in 2 5 5b; do
    ADc="$FIX/state$_case/artifacts"; mkdir -p "$ADc"
    printf 'scope: all\n' > "$FIX/state$_case/scope-manifest.md"
    zb_test_design "$ADc" "DSDECI: proposed — LATEST-DESIGN-$_case"$'\ntype: decision' > /dev/null
    _iter=1; [[ "$_case" == 5 ]] && _iter=2
    ZBUILD_STAGE_INPUTS="" zb_test_dispatch_blocks design "$FIX/state$_case"
    ( cd "$FIX" && ZBUILD_CYCLE_ITER=$_iter ZBUILD_STAGE_TRY=2 _design_stage_run_inner "$FIX/state$_case/scope-manifest.md" "$ADc" >/dev/null 2>&1 ) || true
    Pc="$(tr -s '[:space:]' ' ' < "$TEST_TEMP_DIR/prompt.txt" 2>/dev/null)"
    assert_contains "[SPEC-2] ($_case) the latest design is carried into the prompt" "$Pc" "LATEST-DESIGN-$_case"
    assert_contains "[SPEC-2] ($_case) as YOUR DESIGN" "$Pc" "### YOUR PLAN, AND FINDINGS FOR YOU"
    assert_contains "[SPEC-2] ($_case) every part is re-checked against the code as it is now" "$Pc" "check every part against the code as it is now"
    assert_contains "[SPEC-6] ($_case) every part it keeps is checked against the requirements as they are now" "$Pc" \
        "and the issue's requirements as they are now"
    assert_contains "[SPEC-6] ($_case) ...and what no longer holds is changed" "$Pc" "change what no longer holds"
    if grep -qF 'refine, do not recreate' <<< "$Pc"; then
        assert_fail "[SPEC-3] ($_case) the prompt no longer says 'refine, do not recreate'" "still present"
    else
        assert_pass "[SPEC-3] ($_case) the prompt no longer says 'refine, do not recreate'"
    fi
    if grep -qiE 'earlier in this run|previous attempt|earlier run|SINCE THE PRIOR DESIGN' <<< "$Pc"; then
        assert_fail "[SPEC-5] ($_case) one wording, with no run label" "$(grep -iE 'earlier in this run|previous attempt|earlier run|SINCE THE PRIOR' <<< "$Pc" | sed -n 1,2p)"
    else
        assert_pass "[SPEC-5] ($_case) one wording, with no run label"
    fi
done

cleanup_test_env
print_test_results
exit $((FAIL > 0))
