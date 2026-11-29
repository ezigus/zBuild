## build — pass

- changed docs/adr/ADR-041-flock-serialization-chokepoint.md, scripts/release.sh (+6 / -6)

- over 2 pass(es), 2 iteration(s)
- answered: BUFND-10: wrong — the line exists. The amendment in `docs/adr/ADR-041-flock-serialization-chokepoint.md` contains `` `flock -w "$ZBUILD_CHANGELOG_LOCK_WAIT"` (seconds, default 30) on ``. The earlier quote was not a line in that file.
- answered: RLPERFORMANCE-2: wrong — the `git rev-parse` call is needed to find the lock path before the idempotency check, which must run inside the lock. It runs once per call, and the design fixes that order.
- answered: RLCORRECTNESS-2: done — an earlier try removed the `=~ ^[0-9]+$` fallback to 30 in `scripts/release.sh`. The value now goes straight to `flock -w`, and a bad value fails closed.
- answered: RLSCOPE-2: done — an earlier try removed the same silent replacement in `scripts/release.sh`.
- answered: RLSRE-3: done — an earlier try made a malformed wait fail `flock`, so the release exits 1 with "cannot take CHANGELOG lock".
- answered: RLRULES-4: wrong — the design placed the lock handling inline in `scripts/release.sh`, and the issue names no other code file. The file was already over 500 lines before this change, and splitting it is unrelated work.
- step 1.1: done — scripts/release.sh | error "release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: $_gerr"
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > `flock -w "$ZBUILD_CHANGELOG_LOCK_WAIT"` (seconds, default 30) on
