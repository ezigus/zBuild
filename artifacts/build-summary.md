## build — pass

- changed docs/adr/ADR-041-flock-serialization-chokepoint.md, scripts/release.sh (+8 / -7)

- over 2 pass(es), 2 iteration(s)
- answered: BUFND-11: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | `[DSCLG-1]` (concurrent same version, one section) and `[DSCLG-9]` (idempotent re-run is skipped) added to the amendment's list of enforcing tests.
- answered: RLRULES-5: wrong — the design puts the lock handling inline in `scripts/release.sh`, which is the only code file the issue's scope names. Splitting a file that was already over 500 lines is unrelated work. The finding does not block.
- step 1.1: done — scripts/release.sh | error "release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: $_gerr"
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > `[DSCLG-9]` (idempotent re-run is skipped),
