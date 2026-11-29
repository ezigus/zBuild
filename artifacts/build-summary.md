## build — pass

- changed docs/adr/ADR-041-flock-serialization-chokepoint.md, scripts/release.sh (+12 / -5)

- over 1 pass(es), 1 iteration(s)
- answered: RLREDTEAM-2: done — scripts/release.sh | `warn "release: no lock taken for CHANGELOG write, git failed: $_gerr"` — a git failure inside a checkout now warns on stderr before the unlocked write.
- answered: TAFND-12: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | `tests/integration/release-sh-changelog-lock-test.sh` — the amendment now names the new test file and tests DSCLG-11 to DSCLG-14.
- answered: RLRULES-2: not mine — design must settle where the lock handling lives. It chose inline, and `scripts/release.sh` was already over 500 lines before this change. The `[DSCLG-10]` hit is in `tests/integration/release-sh-test.sh`, which I may not edit.
- step 1.1: done — scripts/release.sh | warn "release: no lock taken for CHANGELOG write, git failed: $_gerr"
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > status line on stderr saying no lock was taken. Enforced by
