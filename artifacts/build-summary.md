## build — pass

- changed no file

- over 1 pass(es), 1 iteration(s)
- answered: TEFND-4: not mine — the test must change: tests/integration/release-notes-coverage-test.sh: its T6 sandbox puts the CHANGELOG outside a git checkout. DSCLG-15 makes that fail closed, so it must be made a git checkout, as the design says for the other release tests.
- answered: TEFND-15: not mine — the test must change: tests/integration/release-orchestrates-docs-test.sh: its sandbox puts the CHANGELOG outside a git checkout. DSCLG-15 makes that fail closed, so it must be made a git checkout.
- answered: TEFND-16: wrong — not reproduced: ran tests/integration/release-sh-apply-test.sh, all 29 pass.
- answered: TEFND-17: wrong — not reproduced: ran tests/integration/release-sh-changelog-lock-test.sh, all 23 pass including DSCLG-2.
- answered: TEFND-18: wrong — not reproduced: ran tests/integration/release-sh-ship-idempotent-test.sh, all 16 pass.
- answered: TEFND-19: wrong — not reproduced: ran tests/integration/release-sh-ship-test.sh, all 20 pass.
- answered: IAFND-5: wrong — not reproduced: DSCLG-1 and DSCLG-2 pass in tests/integration/release-sh-changelog-lock-test.sh. The "not a git repository" failure is the required DSCLG-15 behaviour, and the remaining failing sandboxes belong to the test stage.
- answered: RLRULES-5: wrong — the design puts the lock handling inline in `scripts/release.sh`, the only code file the issue's scope names. Splitting that file is unrelated work.
- not answered: TAFND-20
- step 1.1: done — scripts/release.sh | error "release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: $_gerr"
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > `[DSCLG-9]` (idempotent re-run is skipped),
