# build notes (#2535)
- All plan steps implemented. Own-release-issue count (release_notes_own_closed_count, scripts/lib/release-notes.sh) uses the REST issues listing bounded by `since` (LPLIST-1); uncommitted in the tree for the pipeline to commit.
- Release test files run one by one: all pass (release-flow and release-sim-runner report SKIP). Nothing left to do.
- build-reply.txt answers every finding.
