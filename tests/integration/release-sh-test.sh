#!/usr/bin/env bash
# Tests: scripts/release.sh + scripts/lib/release-notes.sh (REL-B, #874) with
# mocked gh + git seams.
#
# Behavioral coverage for the DoD:
# - --dry-run prints the right version + grouped, per-issue, linked notes and
#   MUTATES NOTHING (idempotent — a sandbox CHANGELOG is byte-identical after).
# - Notes cover every closed issue in the milestone, grouped feat/fix/docs/adr/safety.
# - First-release anchoring on v1.0.0 works; genesis (no tag) fallback works.
# - The plug-and-play versioning note is present (issue #874 requirement).
# - `zbuild release --dry-run` dispatch forwards to release.sh.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "release.sh — per-issue notes + CHANGELOG generator (REL-B / #874)"
setup_test_env "release-sh"

# ─── Mock gh: serves closed issues + merged PRs from fixture env vars ────────
mock_binary "gh" '
GH_CALLS_LOG="${GH_CALLS_LOG:-'"$TEST_TEMP_DIR"'/gh-calls.log}"
echo "gh $*" >> "$GH_CALLS_LOG"

jq_filter=""
for ((i=1; i<=$#; i++)); do
    if [[ "${!i}" == "--jq" ]]; then j=$((i+1)); jq_filter="${!j}"; break; fi
done
_emit() {
    local src="$1"
    if [[ -n "$jq_filter" && -s "$src" ]]; then jq -r "$jq_filter" < "$src"; else cat "$src"; fi
}
case "${1:-} ${2:-}" in
    "repo view")      echo "ezigus/zBuild"; exit 0 ;;
    "issue list")     _emit "${MOCK_ISSUE_LIST_JSON:-/dev/null}"; exit 0 ;;
    "pr list")        _emit "${MOCK_PR_LIST_JSON:-/dev/null}"; exit 0 ;;
    "release view")   exit 1 ;;
    "release create") exit 0 ;;
    "release delete") exit 0 ;;
    "api "*)          printf "[{\"title\":\"Initiative 2.0\",\"open_issues\":0}]\n"; exit 0 ;;
    *) echo "[mock-gh] unhandled: $*" >&2; exit 0 ;;
esac
'

# Deterministic version + repo slug: use the REL-A env seams so no real git/tag
# history is needed. Anchor 1.0, release-count 1; D comes from the issue count.
export ZBUILD_RELEASE_REPO="ezigus/zBuild"
export ZBUILD_VERSION_ANCHOR="1.0"
export ZBUILD_VERSION_RELEASE_COUNT="1"

# REL-D seams: mock git tag creation and redirect tarball output so non-dry-run
# paths in T2/T6 don't touch the real git repo or require gh CLI.
mock_binary "mock-git-tag" '
if [[ "${1:-}" == "tag" && "${2:-}" == "-l" ]]; then exit 0; fi
exit 0
'
export ZBUILD_GIT_TAG_CMD="$TEST_TEMP_DIR/bin/mock-git-tag"
# Doc-publish seam: T2/T6 run the non-dry-run path (_skip_publish=false, since
# ZBUILD_GIT_TAG_CMD is set), which invokes doc_publish_regen/doc_publish_wiki
# (#1467). A log-only stub keeps these hermetic — no real LLM regen / wiki push.
mock_binary "mock-doc-publish" '
exit 0
'
export ZBUILD_DOC_PUBLISH_CMD="$TEST_TEMP_DIR/bin/mock-doc-publish"
export ZBUILD_RELEASE_OUTDIR="$TEST_TEMP_DIR/release-out-rsh"
mkdir -p "$ZBUILD_RELEASE_OUTDIR"

# Pin the closed-since cutoff so the since_iso filter is deterministic and does
# NOT depend on the real v1.0.0 tag date in this worktree. Anything closed/merged
# BEFORE this is excluded from notes + the D count; anything at/after is included.
export ZBUILD_RELEASE_SINCE="2026-07-04T00:00:00Z"

# Closed issues: 5 in-window (one per group feat/fix/docs/adr/safety) + one OLD
# issue (#100, closed BEFORE the cutoff) that MUST be excluded by since_iso.
export MOCK_ISSUE_LIST_JSON="$TEST_TEMP_DIR/issues.json"
cat > "$MOCK_ISSUE_LIST_JSON" <<'EOF'
[
  {"number":100,"title":"pre-window enhancement (must be excluded)","labels":[{"name":"enhancement"}],"closedAt":"2026-07-01T10:00:00Z"},
  {"number":101,"title":"add release notes generator","labels":[{"name":"enhancement"}],"closedAt":"2026-07-05T10:00:00Z"},
  {"number":102,"title":"fix torn-write in changelog prepend","labels":[{"name":"bug"}],"closedAt":"2026-07-06T10:00:00Z"},
  {"number":103,"title":"update wiki release model","labels":[{"name":"documentation"}],"closedAt":"2026-07-07T10:00:00Z"},
  {"number":104,"title":"ADR-048 versioning decision","labels":[{"name":"adr"}],"closedAt":"2026-07-08T10:00:00Z"},
  {"number":105,"title":"redaction chokepoint audit","labels":[{"name":"security"}],"closedAt":"2026-07-09T10:00:00Z"}
]
EOF
# Merged PRs: one in-window (#201) + one OLD (#200, merged BEFORE cutoff) that
# MUST be excluded by since_iso.
export MOCK_PR_LIST_JSON="$TEST_TEMP_DIR/prs.json"
cat > "$MOCK_PR_LIST_JSON" <<'EOF'
[
  {"number":200,"title":"pre-window merged PR (must be excluded)","labels":[{"name":"enhancement"}],"mergedAt":"2026-07-01T11:00:00Z"},
  {"number":201,"title":"feat: wire release subcommand","labels":[{"name":"enhancement"}],"mergedAt":"2026-07-06T11:00:00Z"}
]
EOF

# ─── T1: first-release dry-run — version + grouped, linked, per-issue notes ──
export ZBUILD_RELEASE_LAST_TAG="v1.0.0"   # first-release anchor exists
out="$(bash "$REPO_ROOT/scripts/release.sh" --dry-run --milestone "Initiative 1.1" 2>&1)" \
    || { echo "$out"; assert_fail "release --dry-run exits 0"; exit 1; }
assert_pass "release --dry-run exits 0"

# D = 5 closed issues → version 1.0.1.5, tag v1.0.1.5
assert_contains "T1: planned version 1.0.1.5 (D=5 closed issues)" "$out" "planned version: 1.0.1.5"
assert_contains "T1: planned tag v1.0.1.5" "$out" "planned tag:     v1.0.1.5"
assert_contains "T1: anchors on first-release tag v1.0.0" "$out" "since tag:       v1.0.0"

# Every closed issue present + LINKED (per-issue notes).
for n in 101 102 103 104 105; do
    assert_contains "T1: issue #$n present" "$out" "#$n"
    assert_contains "T1: issue #$n linked" "$out" "/issues/$n)"
done
# Merged PR present + linked.
assert_contains "T1: PR #201 present" "$out" "#201"
assert_contains "T1: PR #201 linked to /pull/" "$out" "/pull/201)"

# since_iso filter: the pre-window issue/PR (closed/merged before the cutoff)
# MUST be excluded from the notes.
if [[ "$out" == *"/issues/100)"* ]]; then
    assert_fail "T1: pre-window issue #100 leaked past since_iso filter"
else
    assert_pass "T1: pre-window issue #100 excluded by since_iso"
fi
if [[ "$out" == *"/pull/200)"* ]]; then
    assert_fail "T1: pre-window PR #200 leaked past since_iso filter"
else
    assert_pass "T1: pre-window PR #200 excluded by since_iso"
fi

# Grouping headings.
assert_contains "T1: Features group" "$out" "### Features"
assert_contains "T1: Fixes group"    "$out" "### Fixes"
assert_contains "T1: Docs group"     "$out" "### Docs"
assert_contains "T1: Architecture group" "$out" "### Architecture"
assert_contains "T1: Safety group"   "$out" "### Safety"

# Plug-and-play requirement (#874): the note must convey swappable versioning.
assert_contains "T1: plug-and-play note present" "$out" "plug-and-play"
assert_contains "T1: note cites ADR-011/048" "$out" "ADR-011"
assert_contains "T1: note frames scheme as one example" "$out" "one example"

# ─── T2: --dry-run mutates nothing; non-dry-run DOES prepend (bidirectional) ──
sandbox_changelog="$TEST_TEMP_DIR/CHANGELOG.md"
sandbox_vf_t2="$TEST_TEMP_DIR/VERSION-t2"
cp "$REPO_ROOT/CHANGELOG.md" "$sandbox_changelog"
# The locked writer needs a git dir for its lock; a non-git sandbox fails closed.
git -C "$TEST_TEMP_DIR" init -q
before="$(shasum -a 256 "$sandbox_changelog" | awk '{print $1}')"
# Point the dry-run at the sandbox changelog so the assertion is real, not vacuous.
ZBUILD_RELEASE_CHANGELOG="$sandbox_changelog" \
    bash "$REPO_ROOT/scripts/release.sh" --dry-run --milestone "Initiative 1.1" >/dev/null 2>&1
after="$(shasum -a 256 "$sandbox_changelog" | awk '{print $1}')"
assert_eq "[SPEC-10] T2: --dry-run does not mutate the configured CHANGELOG" "$before" "$after"
# Bidirectional: a NON-dry-run against the SAME sandbox path DOES mutate it.
# ZBUILD_RELEASE_NO_PUSH skips the git/gh PR workflow; ZBUILD_RELEASE_VERSION_FILE
# sandboxes the VERSION write so the real repo VERSION is not touched.
ZBUILD_RELEASE_CHANGELOG="$sandbox_changelog" \
ZBUILD_RELEASE_VERSION_FILE="$sandbox_vf_t2" \
ZBUILD_RELEASE_NO_PUSH=1 \
    bash "$REPO_ROOT/scripts/release.sh" --milestone "Initiative 1.1" >/dev/null 2>&1
mutated="$(shasum -a 256 "$sandbox_changelog" | awk '{print $1}')"
if [[ "$before" != "$mutated" ]]; then
    assert_pass "T2: non-dry-run DOES prepend to the configured CHANGELOG"
else
    assert_fail "T2: non-dry-run did not mutate the configured CHANGELOG"
fi
# Also confirm the real repo CHANGELOG untouched by dry-run.
real_before="$(shasum -a 256 "$REPO_ROOT/CHANGELOG.md" | awk '{print $1}')"
bash "$REPO_ROOT/scripts/release.sh" --dry-run >/dev/null 2>&1
real_after="$(shasum -a 256 "$REPO_ROOT/CHANGELOG.md" | awk '{print $1}')"
assert_eq "T2: --dry-run leaves repo CHANGELOG untouched" "$real_before" "$real_after"

# ─── T3: idempotent — two dry-runs produce identical output ─────────────────
out_a="$(bash "$REPO_ROOT/scripts/release.sh" --dry-run --milestone "Initiative 1.1" 2>&1)"
out_b="$(bash "$REPO_ROOT/scripts/release.sh" --dry-run --milestone "Initiative 1.1" 2>&1)"
assert_eq "T3: dry-run is idempotent" "$out_a" "$out_b"

# ─── T4: genesis fallback — no prior tag, empty since_iso includes ALL ───────
# Genesis = no tag AND no cutoff → every closed issue/PR is included (D counts
# the pre-window #100/#200 too). Unset the pinned cutoff to exercise this.
export ZBUILD_RELEASE_LAST_TAG=""   # simulate a repo with no tags at all
saved_since="$ZBUILD_RELEASE_SINCE"
unset ZBUILD_RELEASE_SINCE
out_gen="$(bash "$REPO_ROOT/scripts/release.sh" --dry-run --milestone "Initiative 1.1" 2>&1)" \
    || { echo "$out_gen"; assert_fail "genesis dry-run exits 0"; exit 1; }
assert_contains "T4: genesis path notes no prior tag" "$out_gen" "genesis"
# 6 closed issues (incl. pre-window #100) → D=6 → 1.0.1.6.
assert_contains "T4: genesis includes all closed issues (D=6 → 1.0.1.6)" "$out_gen" "planned version: 1.0.1.6"
assert_contains "T4: genesis includes the pre-window issue #100" "$out_gen" "/issues/100)"
export ZBUILD_RELEASE_SINCE="$saved_since"
export ZBUILD_RELEASE_LAST_TAG="v1.0.0"

# ─── T5: --major cadence flag bumps A, resets B.C ────────────────────────────
out_major="$(bash "$REPO_ROOT/scripts/release.sh" --dry-run --major --milestone "Initiative 1.1" 2>&1)"
assert_contains "T5: --major cadence bumps A, resets z → 2.0.0.0" "$out_major" "planned version: 2.0.0.0"

# ─── T6: CHANGELOG prepend (non-dry-run) preserves [1.0.0] section ──────────
# Point release.sh at a sandbox CHANGELOG via the ZBUILD_RELEASE_CHANGELOG seam
# so the real repo CHANGELOG is never touched. Sandbox VERSION too.
sandbox_cl="$TEST_TEMP_DIR/CHANGELOG-t6.md"
sandbox_vf_t6="$TEST_TEMP_DIR/VERSION-t6"
cp "$REPO_ROOT/CHANGELOG.md" "$sandbox_cl"
ZBUILD_RELEASE_CHANGELOG="$sandbox_cl" \
ZBUILD_RELEASE_VERSION_FILE="$sandbox_vf_t6" \
ZBUILD_RELEASE_NO_PUSH=1 \
    bash "$REPO_ROOT/scripts/release.sh" --milestone "Initiative 1.1" >/dev/null 2>&1
new_changelog="$(cat "$sandbox_cl")"
assert_contains "T6: prepend keeps [1.0.0] section" "$new_changelog" "## [1.0.0]"
assert_contains "T6: prepend adds [1.0.1.5] section" "$new_changelog" "## [1.0.1.5]"
assert_contains "T6: Keep-a-Changelog header preserved" "$new_changelog" "Keep a Changelog"
# New section is ABOVE the old one.
new_line="$(grep -n '## \[1.0.1.5\]' <<<"$new_changelog" | sed -n 1p | cut -d: -f1)"
old_line="$(grep -n '## \[1.0.0\]'   <<<"$new_changelog" | sed -n 1p | cut -d: -f1)"
if [[ -n "$new_line" && -n "$old_line" && "$new_line" -lt "$old_line" ]]; then
    assert_pass "T6: new release section prepended above [1.0.0]"
else
    assert_fail "T6: new section not above [1.0.0] (new=$new_line old=$old_line)"
fi

# ─── T7: `zbuild release --dry-run` dispatch forwards to release.sh ──────────
out_cli="$(bash "$REPO_ROOT/scripts/zbuild" release --dry-run --milestone "Initiative 1.1" 2>&1)" \
    || { echo "$out_cli"; assert_fail "zbuild release --dry-run exits 0"; exit 1; }
assert_contains "[SPEC-11] T7: zbuild release dispatch works" "$out_cli" "planned version: 1.1.0.0"

# ─── T8: usage lists the release subcommand ─────────────────────────────────
help_out="$(bash "$REPO_ROOT/scripts/zbuild" --help 2>&1)"
assert_contains "[SPEC-12] T8: --help documents release" "$help_out" "release"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
