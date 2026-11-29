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

# ─── DSCLG: _release_prepend_changelog serialises on a git-dir lock (#1608) ───
# release.sh runs main() on source, so extract just the function under test.
_dsclg_fn="$TEST_TEMP_DIR/dsclg-fn.sh"
awk '/^_release_prepend_changelog\(\) \{/{f=1} f{print} f && /^}/{exit}' \
    "$REPO_ROOT/scripts/release.sh" > "$_dsclg_fn"
[[ -s "$_dsclg_fn" ]] || assert_fail "DSCLG setup: _release_prepend_changelog extracted from release.sh"

# _dsclg_call <repo> <version> [shell prefix]: run the function from inside repo.
_dsclg_call() {
    local repo="$1" ver="$2" pre="${3:-}"
    ( cd "$repo" && bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$2"
        '"$pre"'
        _release_prepend_changelog "$3/CHANGELOG.md" "## [$4]
- entry $4" "$4"' _ "$REPO_ROOT" "$_dsclg_fn" "$repo" "$ver" )
}

_dsclg_repo() {
    local r="$1"
    mkdir -p "$r"
    git -C "$r" init -q
    git -C "$r" config user.email t@example.com
    git -C "$r" config user.name t
    printf '# Changelog\n\nKeep a Changelog header.\n\n## [1.0.0]\n- first\n' > "$r/CHANGELOG.md"
    git -C "$r" add CHANGELOG.md
    git -C "$r" commit -q -m init
}

_dsclg_count() { grep -cE "^## \[$2\]" "$1/CHANGELOG.md" || true; }

# Two calls released together by a busy barrier (no sleep).
_dsclg_pair() {
    local repo="$1" v1="$2" v2="$3" go="$TEST_TEMP_DIR/dsclg-go-$$"
    rm -f "$go"
    ( until [[ -e "$go" ]]; do :; done; _dsclg_call "$repo" "$v1" ) >/dev/null 2>&1 &
    local p1=$!
    ( until [[ -e "$go" ]]; do :; done; _dsclg_call "$repo" "$v2" ) >/dev/null 2>&1 &
    local p2=$!
    : > "$go"
    wait "$p1" || true
    wait "$p2" || true
    rm -f "$go"
}

# Given — repeated rounds, each a fresh CHANGELOG with header and [1.0.0]
# When — two different-version calls run concurrently
# Then — both new sections sit above [1.0.0], header intact, no duplicates
_diff_bad=0
for _round in 1 2 3 4 5 6 7 8 9 10 11 12; do
    _r="$TEST_TEMP_DIR/dsclg-diff-$_round"; _dsclg_repo "$_r"
    _dsclg_pair "$_r" 1.0.1.1 1.0.1.2
    _cl="$_r/CHANGELOG.md"
    _la="$(grep -nE '^## \[1\.0\.1\.1\]' "$_cl" | cut -d: -f1 || true)"
    _lb="$(grep -nE '^## \[1\.0\.1\.2\]' "$_cl" | cut -d: -f1 || true)"
    _lo="$(grep -nE '^## \[1\.0\.0\]' "$_cl" | cut -d: -f1 || true)"
    if [[ "$_la" =~ ^[0-9]+$ && "$_lb" =~ ^[0-9]+$ && "$_lo" =~ ^[0-9]+$ ]] \
       && (( _la < _lo && _lb < _lo )) \
       && [[ "$(sed -n 1p "$_cl")" == "# Changelog" ]] \
       && grep -q 'Keep a Changelog header' "$_cl"; then
        :
    else
        _diff_bad=$((_diff_bad + 1))
    fi
done
if [[ "$_diff_bad" -eq 0 ]]; then
    assert_pass "[DSCLG-2] concurrent different-version prepends keep both sections above [1.0.0], header intact"
else
    assert_fail "[DSCLG-2] different-version race lost or misplaced a section in ${_diff_bad}/12 rounds"
fi

# Given — repeated rounds, each a fresh CHANGELOG with header and [1.0.0]
# When — two same-version calls run concurrently
# Then — exactly one section for that version, and [1.0.0] is still present
_same_bad=0
for _round in 1 2 3 4 5 6 7 8 9 10 11 12; do
    _r="$TEST_TEMP_DIR/dsclg-same-$_round"; _dsclg_repo "$_r"
    _dsclg_pair "$_r" 1.0.1.5 1.0.1.5
    if [[ "$(_dsclg_count "$_r" '1\.0\.1\.5')" != "1" ]] \
       || [[ "$(_dsclg_count "$_r" '1\.0\.0')" != "1" ]]; then
        _same_bad=$((_same_bad + 1))
    fi
done
if [[ "$_same_bad" -eq 0 ]]; then
    assert_pass "[DSCLG-1] concurrent same-version prepends leave exactly one section and keep [1.0.0]"
else
    assert_fail "[DSCLG-1] same-version race duplicated or lost a section in ${_same_bad}/12 rounds"
fi

# Given — another process holds the lock and, while holding it, writes V's section
_in="$TEST_TEMP_DIR/dsclg-inside"; _dsclg_repo "$_in"
_in_file="$(git -C "$_in" rev-parse --absolute-git-dir)/zbuild-changelog.lock"
_in_marker="$TEST_TEMP_DIR/dsclg-in-held"; _in_fifo="$TEST_TEMP_DIR/dsclg-in-fifo"
mkfifo "$_in_fifo"
flock "$_in_file" bash -c '
    touch "$1"; read -r _ < "$2"
    printf "# Changelog\n\nKeep a Changelog header.\n\n## [1.0.1.6]\n- by holder\n\n## [1.0.0]\n- first\n" > "$3"' \
    _ "$_in_marker" "$_in_fifo" "$_in/CHANGELOG.md" &
_in_pid=$!
_n=0
until [[ -e "$_in_marker" ]] || (( ++_n > 2000000 )); do :; done
# When — the function is called for V, then the holder writes and releases
(
    cd "$_in" && bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$2"
        rc=0
        _release_prepend_changelog "$3/CHANGELOG.md" "## [1.0.1.6]
- by caller" "1.0.1.6" || rc=$?
        echo "RC=$rc SKIPPED=${_RELEASE_CHANGELOG_SKIPPED:-unset}"' \
        _ "$REPO_ROOT" "$_dsclg_fn" "$_in"
) > "$TEST_TEMP_DIR/dsclg-in-out" 2>&1 &
_in_caller=$!
# release the holder once the caller is blocked in flock (or has already finished)
_n=0
while kill -0 "$_in_caller" 2>/dev/null && (( ++_n < 300000 )); do
    _desc=" $_in_caller"
    for _i in 1 2 3 4; do
        _desc+=" $(ps -e -o pid=,ppid= | awk -v s="$_desc " '{ if (index(s, " "$2" ")) printf "%s ", $1 }')"
    done
    _blocked="$(ps -e -o pid=,stat=,args= | awk -v s="$_desc " 'index(s, " "$1" ") && $2 ~ /^S/ && $0 ~ /flock/' || true)"
    [[ -n "$_blocked" ]] && break
done
echo go > "$_in_fifo"
wait "$_in_pid" || true
wait "$_in_caller" || true
_in_out="$(cat "$TEST_TEMP_DIR/dsclg-in-out")"
# Then — exits zero and reports skipped; exactly one section for V
assert_contains "[DSCLG-10] check inside the lock: exit zero and section reported skipped" \
    "$_in_out" "RC=0 SKIPPED=1"
if [[ "$(_dsclg_count "$_in" '1\.0\.1\.6')" == "1" ]]; then
    assert_pass "[DSCLG-10] CHANGELOG holds exactly one section for V"
else
    assert_fail "[DSCLG-10] expected one [1.0.1.6] section, got $(_dsclg_count "$_in" '1\.0\.1\.6')"
fi

# Given — another process holds the lock file in the git dir; wait is 0
_lk="$TEST_TEMP_DIR/dsclg-lock"; _dsclg_repo "$_lk"
_lk_file="$(git -C "$_lk" rev-parse --absolute-git-dir)/zbuild-changelog.lock"
_lk_marker="$TEST_TEMP_DIR/dsclg-held"; _lk_fifo="$TEST_TEMP_DIR/dsclg-fifo"
mkfifo "$_lk_fifo"
flock "$_lk_file" bash -c 'touch "$1"; read -r _ < "$2"' _ "$_lk_marker" "$_lk_fifo" &
_lk_pid=$!
_n=0
until [[ -e "$_lk_marker" ]] || (( ++_n > 2000000 )); do :; done
_lk_before="$TEST_TEMP_DIR/dsclg-before.md"
cp "$_lk/CHANGELOG.md" "$_lk_before"
# When — the function is called
_lk_rc=0
_lk_out="$(_dsclg_call "$_lk" 1.0.1.9 'export ZBUILD_CHANGELOG_LOCK_WAIT=0' 2>&1)" || _lk_rc=$?
# Then — non-zero exit, output names the lock, CHANGELOG byte-for-byte unchanged
if [[ -e "$_lk_marker" && "$_lk_rc" -ne 0 ]]; then
    assert_pass "[DSCLG-3] lock timeout exits non-zero"
else
    assert_fail "[DSCLG-3] lock timeout must exit non-zero (rc=${_lk_rc})"
fi
assert_contains "[DSCLG-3] lock timeout output names the lock file" "$_lk_out" "zbuild-changelog.lock"
if [[ -e "$_lk_marker" ]] \
   && cmp -s "$_lk/CHANGELOG.md" "$_lk_before"; then
    assert_pass "[DSCLG-4] lock timeout leaves the CHANGELOG unchanged"
else
    assert_fail "[DSCLG-4] CHANGELOG changed despite lock timeout"
fi
# Cleanup — release the holder
echo go > "$_lk_fifo"
wait "$_lk_pid" || true

# Given — a temp git repo with a committed CHANGELOG
_ok="$TEST_TEMP_DIR/dsclg-ok"; _dsclg_repo "$_ok"
# When — the function succeeds
_ok_rc=0
_dsclg_call "$_ok" 1.0.1.3 >/dev/null 2>&1 || _ok_rc=$?
# Then — only the CHANGELOG is dirty, and the lock lives in the git dir
_ok_status="$(git -C "$_ok" status --porcelain)"
if [[ "$_ok_rc" -eq 0 && "$_ok_status" == " M CHANGELOG.md" ]]; then
    assert_pass "[DSCLG-7] successful call leaves only CHANGELOG.md modified"
else
    assert_fail "[DSCLG-7] expected only ' M CHANGELOG.md' (rc=${_ok_rc}) got: ${_ok_status}"
fi
assert_file_exists "[DSCLG-7] lock file exists in the git dir" \
    "$(git -C "$_ok" rev-parse --absolute-git-dir)/zbuild-changelog.lock"

# Given — zbuild_has_flock reports false
_nf="$TEST_TEMP_DIR/dsclg-noflock"; _dsclg_repo "$_nf"
# When — the function is called
_nf_rc=0
_dsclg_call "$_nf" 1.0.1.4 'zbuild_has_flock() { return 1; }' >/dev/null 2>&1 || _nf_rc=$?
# Then — the section is written and the call exits zero
if [[ "$_nf_rc" -eq 0 && "$(_dsclg_count "$_nf" '1\.0\.1\.4')" == "1" ]]; then
    assert_pass "[DSCLG-8] without flock the section is still written, exit 0"
else
    assert_fail "[DSCLG-8] no-flock write failed (rc=${_nf_rc})"
fi

# Given — a CHANGELOG in a directory that is not inside a git repository
_ng="$TEST_TEMP_DIR/dsclg-nogit"
mkdir -p "$_ng"
printf '# Changelog\n\nKeep a Changelog header.\n\n## [1.0.0]\n- first\n' > "$_ng/CHANGELOG.md"
_ng_ceiling="GIT_CEILING_DIRECTORIES=$TEST_TEMP_DIR"
# When — the function is called
_ng_rc=0
_ng_gitrc=0
( cd "$_ng" && GIT_CEILING_DIRECTORIES="$TEST_TEMP_DIR" git rev-parse --git-dir >/dev/null 2>&1 ) || _ng_gitrc=$?
_dsclg_call "$_ng" 1.0.1.7 "export $_ng_ceiling" >/dev/null 2>&1 || _ng_rc=$?
# Then — the section is written, exit zero, and no lock file appears
if [[ "$_ng_gitrc" -ne 0 && "$_ng_rc" -eq 0 && "$(_dsclg_count "$_ng" '1\.0\.1\.7')" == "1" \
      && "$(_dsclg_count "$_ng" '1\.0\.0')" == "1" ]]; then
    assert_pass "[DSCLG-11] CHANGELOG outside a git checkout is written unlocked, exit 0"
else
    assert_fail "[DSCLG-11] non-git write failed (gitrc=${_ng_gitrc} rc=${_ng_rc})"
fi
if [[ ! -e "$_ng/zbuild-changelog.lock" && ! -e "$_ng/.git/zbuild-changelog.lock" ]]; then
    assert_pass "[DSCLG-11] no zbuild-changelog.lock created in the directory"
else
    assert_fail "[DSCLG-11] a lock file was created outside a git checkout"
fi

# Given — a git repo whose CHANGELOG already holds V's section from a first call
_ix="$TEST_TEMP_DIR/dsclg-idem"; _dsclg_repo "$_ix"
_dsclg_call "$_ix" 1.0.1.8 >/dev/null 2>&1 || true
_ix_after_first="$TEST_TEMP_DIR/dsclg-idem-first.md"
cp "$_ix/CHANGELOG.md" "$_ix_after_first"
# When — the locked writer is called again for the same version
_ix_out="$(cd "$_ix" && bash -c '
    source "$1/scripts/lib/helpers.sh"; source "$2"
    rc=0
    _release_prepend_changelog "$3/CHANGELOG.md" "## [1.0.1.8]
- entry 1.0.1.8" "1.0.1.8" || rc=$?
    echo "RC=$rc SKIPPED=${_RELEASE_CHANGELOG_SKIPPED:-unset}"' _ "$REPO_ROOT" "$_dsclg_fn" "$_ix" 2>&1)"
# Then — idempotent skip: exit zero, reported skipped, CHANGELOG unchanged
assert_contains "[DSCLG-9] idempotent re-run through the locked writer exits 0 and is skipped" \
    "$_ix_out" "RC=0 SKIPPED=1"
if cmp -s "$_ix/CHANGELOG.md" "$_ix_after_first" && [[ "$(_dsclg_count "$_ix" '1\.0\.1\.8')" == "1" ]]; then
    assert_pass "[DSCLG-9] idempotent re-run leaves exactly one section, CHANGELOG unchanged"
else
    assert_fail "[DSCLG-9] idempotent re-run changed the CHANGELOG"
fi

# A flock shim that records its arguments, then runs the real flock.
_wt_shim="$TEST_TEMP_DIR/dsclg-flock-shim"
mkdir -p "$_wt_shim"
_wt_real="$(command -v flock || true)"
[[ -n "$_wt_real" ]] || assert_fail "DSCLG-12/13 setup: a real flock is installed"
cat > "$_wt_shim/flock" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\$DSCLG_FLOCK_LOG"
exec "$_wt_real" "\$@"
EOF
chmod +x "$_wt_shim/flock"

# _dsclg_wait_arg <log>: the seconds given to flock -w (-w N or -wN), empty if none.
_dsclg_wait_arg() {
    local line
    while IFS= read -r line; do
        if [[ "$line" =~ (^|[[:space:]])-w[[:space:]]*([0-9]+)([[:space:]]|$) ]]; then
            printf '%s' "${BASH_REMATCH[2]}"
            return 0
        fi
    done < "$1"
    return 0
}

# Given — ZBUILD_CHANGELOG_LOCK_WAIT is 7
_w7="$TEST_TEMP_DIR/dsclg-wait7"; _dsclg_repo "$_w7"
_w7_log="$TEST_TEMP_DIR/dsclg-wait7.log"; : > "$_w7_log"
# When — the function is called
_w7_rc=0
_dsclg_call "$_w7" 1.0.1.10 "export DSCLG_FLOCK_LOG='$_w7_log' PATH='$_wt_shim':\"\$PATH\" ZBUILD_CHANGELOG_LOCK_WAIT=7" \
    >/dev/null 2>&1 || _w7_rc=$?
# Then — flock was given a 7 second wait, and the call exits zero
assert_eq "[DSCLG-12] the lock wait flock is given is 7 seconds" "7" "$(_dsclg_wait_arg "$_w7_log")"
if [[ "$_w7_rc" -eq 0 && "$(_dsclg_count "$_w7" '1\.0\.1\.10')" == "1" ]]; then
    assert_pass "[DSCLG-12] call with a 7 second wait exits zero and writes the section"
else
    assert_fail "[DSCLG-12] call with wait 7 failed (rc=${_w7_rc})"
fi

# Given — ZBUILD_CHANGELOG_LOCK_WAIT is unset
_wd="$TEST_TEMP_DIR/dsclg-waitdef"; _dsclg_repo "$_wd"
_wd_log="$TEST_TEMP_DIR/dsclg-waitdef.log"; : > "$_wd_log"
# When — the function is called
_wd_rc=0
_dsclg_call "$_wd" 1.0.1.11 "unset ZBUILD_CHANGELOG_LOCK_WAIT; export DSCLG_FLOCK_LOG='$_wd_log' PATH='$_wt_shim':\"\$PATH\"" \
    >/dev/null 2>&1 || _wd_rc=$?
# Then — flock was given a 30 second wait, and the call exits zero
assert_eq "[DSCLG-13] the default lock wait flock is given is 30 seconds" "30" "$(_dsclg_wait_arg "$_wd_log")"
if [[ "$_wd_rc" -eq 0 && "$(_dsclg_count "$_wd" '1\.0\.1\.11')" == "1" ]]; then
    assert_pass "[DSCLG-13] call with the default wait exits zero and writes the section"
else
    assert_fail "[DSCLG-13] call with default wait failed (rc=${_wd_rc})"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
