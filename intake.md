[bug] release: _release_prepend_changelog check-then-write race can duplicate (or drop) a CHANGELOG section

## Goal

Two releases can never add the same CHANGELOG section twice, or lose one.

## What is wrong today

- `_release_prepend_changelog` (`scripts/release.sh`) checks for the section with `grep` and then writes it with `mv`, without a lock. Two processes in one checkout can both pass the check.
- Most of the real exposure is elsewhere:
  - the `--ship` preflight already refuses a dirty tree;
  - a second run collides on the branch and tag first;
  - in CI each runner has its own checkout. Overlapping release runs are not yet prevented: #1602 adds the one-at-a-time group to `release.yml`.

## Decision

- **A CHANGELOG write that cannot get its lock fails the release** (fail closed): non-zero exit, a message naming the lock file, and the CHANGELOG unchanged. This is an exception to ADR-041's "fail soft on timeout" rule for authoritative writers, recorded as an ADR-041 amendment.
- **The wait is bounded and set by one variable**, `ZBUILD_CHANGELOG_LOCK_WAIT` (seconds, default 30), passed to `flock -w`. A test sets it to 0, so no test waits on a clock.
- **The lock file is outside the working tree**: `$(git rev-parse --git-dir)/zbuild-changelog.lock`. A lock file in the checkout would make the tree dirty, and `--ship` refuses a dirty tree.
- **Without `flock`** (`zbuild_has_flock` false), the write runs unlocked, as ADR-041's fallback says. `flock` is a required install tool (ADR-005), so this is a fallback, not a supported mode.
- The check for an existing section and the write both happen inside the lock.

## ADR

**Amend ADR-041** (flock serialization chokepoint): the release CHANGELOG writer fails closed on a lock timeout, with its wait variable and lock path. ADR-041 is in `config/adr-enforcement-baseline.txt`, so the amendment names its enforcing tests inline.

## Required behavior

Write each as a test first and watch it fail.

- **R1.** Two concurrent `_release_prepend_changelog` calls for the same version in one checkout produce exactly one section.
- **R2.** Two concurrent calls for different versions produce both sections, newest first.
- **R3.** With the lock held by another process and `ZBUILD_CHANGELOG_LOCK_WAIT=0`, the call exits non-zero, its message names the lock file, and the CHANGELOG is byte-for-byte unchanged.
- **R4.** After a successful call, `git status --porcelain` shows only the CHANGELOG change: the lock file is not in the working tree.

Tests hold the lock with a real `flock` in a temp repo, and wait for a marker file the holder writes, never on a `sleep`.

## Scope

- **Code:** `scripts/release.sh` (`_release_prepend_changelog`, using `zbuild_has_flock` from `scripts/lib/compat.sh`).
- **ADR:** `docs/adr/ADR-041-flock-serialization-chokepoint.md`.
- **Tests:**
  - `tests/integration/release-sh-ship-idempotent-test.sh`
  - `tests/integration/release-sh-test.sh`
  - `tests/integration/release-sh-apply-test.sh`
