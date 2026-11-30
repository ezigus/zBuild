## build — pass

- changed no file

- over 1 pass(es), 1 iteration(s)
- answered: TEFND-4: wrong — not reproduced: ran tests/integration/release-notes-coverage-test.sh, all 19 pass; the T6 sandbox is now a git checkout.
- answered: TEFND-15: wrong — not reproduced: ran tests/integration/release-orchestrates-docs-test.sh, all 7 pass.
- answered: IAFND-5: wrong — scripts/release.sh | `_gd="$(LC_ALL=C git -C "$dir" rev-parse --absolute-git-dir 2>&1)" || { _gerr="$_gd"; _gd=""; }` — the whole prepend runs under `flock -w "$_wait"`, and DSCLG-1 and DSCLG-2 pass in release-sh-changelog-lock-test.sh. Failing closed outside a git checkout is the DSCLG-15 behaviour the design requires.
- answered: RLRULES-5: wrong — the design puts the lock handling inline in `_release_prepend_changelog` and no other code file is in scope. It is the one function that holds the check-then-write, and splitting an oversize file is unrelated work.
- not answered: TAFND-21
- step 1.1: done — scripts/release.sh | if ! flock -w "$_wait" "$_lock_fd"; then
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > `[DSCLG-9]` (idempotent re-run is skipped),
