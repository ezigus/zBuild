## build — pass

- changed docs/adr/ADR-041-flock-serialization-chokepoint.md, scripts/release.sh (+44 / -9)

- over 2 pass(es), 2 iteration(s)
- answered: BUFND-2: done — scripts/release.sh | if [[ -z "$_gd" ]]; then — `_release_prepend_changelog` now errors and exits 1 when no git dir is found, instead of writing unlocked.
- answered: DSCLG-2: not mine — design must settle the no-git-dir conflict: tests/integration/release-sh-test.sh aborts at T2 before reaching this assertion, because step 1.1 fails closed outside a git repo.
- step 1.1: done — scripts/release.sh | error "release: no git dir found for $dir; cannot take the CHANGELOG lock"
- step 2.1: done — docs/adr/ADR-041-flock-serialization-chokepoint.md | > **Amended 2026-11-29 (#1608).** The release CHANGELOG writer (`_release_prepend_changelog` in
