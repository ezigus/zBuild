## design — fail

- the design fails 2 check(s)

The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged.
- answered: DSFND-17: done — no new lib; the lock is taken inside `_release_prepend_changelog` in `scripts/release.sh`, reusing the `core/state/atomic.sh` acquire-and-fail-closed pattern.
- answered: DSFND-18: done — the step that created `scripts/lib/release-changelog-lock.sh` is removed. Code changes stay in `scripts/release.sh`, the file the issue's scope lists, plus the ADR doc.
- answered: DSFND-19: done — the Decision and Placement bullets now agree: no new lib, all inside `scripts/release.sh`.
- answered: DSFND-20: done — the design reuses the existing flock acquire-and-fail-closed pattern and adds no second mechanism.
- answered: BUFND-9: wrong — `scripts/release.sh` was already 819 lines before this change. The issue's scope names no other code file, and the findings above require the lock to stay in `release.sh`. There is no size baseline file to amend. Splitting `release.sh` is unrelated work.
