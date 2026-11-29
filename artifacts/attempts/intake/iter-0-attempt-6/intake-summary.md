## intake — pass

- 24 requirement(s): RQLOCK-15, RQLOCK-19, RQADR-5, RQLOCK-8, RQLOCK-9, RQLOCK-7, RQLOCK-11, RQLOCK-12, RQLOCK-3, RQLOCK-4, RQADR-1, RQADR-3, RQADR-2, RQLOCK-1, RQLOCK-2, RQLOCK-14, RQLOCK-6, RQLOCK-10, RQTEST-1, RQLOCK-5, RQADR-4, RQLOCK-16, RQLOCK-17, RQLOCK-18

- RQLOCK-15: Two releases can never add the same CHANGELOG section twice, or lose one.
- RQLOCK-19: A CHANGELOG write that cannot get its lock fails the release (fail closed): non-zero exit, a message naming the lock file, and the CHANGELOG unchanged.
- RQADR-5: This is an exception to ADR-041's "fail soft on timeout" rule for authoritative writers, recorded as an ADR-041 amendment.
- RQLOCK-8: The wait is bounded and set by one variable, `ZBUILD_CHANGELOG_LOCK_WAIT` (seconds, default 30), passed to `flock -w`.
- RQLOCK-9: A test sets `ZBUILD_CHANGELOG_LOCK_WAIT` to 0, so no test waits on a clock.
- RQLOCK-7: The lock file is outside the working tree: `$(git rev-parse --git-dir)/zbuild-changelog.lock`.
- RQLOCK-11: Without `flock` (`zbuild_has_flock` false), the write runs unlocked, as ADR-041's fallback says.
- RQLOCK-12: The check for an existing section and the write both happen inside the lock.
- RQLOCK-3: A lock timeout in `_release_prepend_changelog` fails the release: it exits non-zero, prints a message naming the lock, and leaves the CHANGELOG unchanged.
- RQLOCK-4: A CHANGELOG write that cannot get its lock fails the release (fail closed): non-zero exit, and a message naming the lock.
- RQADR-1: The ADR-041 amendment records that the release CHANGELOG writer fails closed on a lock timeout, as an exception to ADR-041's "fail soft" rule.
- RQADR-3: Amend ADR-041 (flock serialization chokepoint): the release CHANGELOG writer fails closed on a lock timeout, with its wait variable and lock path.
- RQADR-2: The ADR-041 amendment names its enforcing tests inline.
- RQLOCK-1: Two concurrent `_release_prepend_changelog` calls for the same version in one checkout produce exactly one section.
- RQLOCK-2: Two concurrent calls for different versions produce both sections, newest first.
- RQLOCK-14: With the lock held by another process and `ZBUILD_CHANGELOG_LOCK_WAIT=0`, the call exits non-zero, its message names the lock file, and the CHANGELOG is byte-for-byte unchanged.
- RQLOCK-6: After a successful call, `git status --porcelain` shows only the CHANGELOG change: the lock file is not in the working tree.
- RQLOCK-10: Tests hold the lock with a real `flock` in a temp repo, and wait for a marker file the holder writes, never on a `sleep`.
- RQTEST-1: Write each as a test first and watch it fail.
- RQLOCK-5: Code: `scripts/release.sh` (`_release_prepend_changelog`, using `zbuild_has_flock` from `scripts/lib/compat.sh`).
- RQADR-4: `docs/adr/ADR-041-flock-serialization-chokepoint.md`
- RQLOCK-16: `tests/integration/release-sh-ship-idempotent-test.sh`
- RQLOCK-17: `tests/integration/release-sh-test.sh`
- RQLOCK-18: `tests/integration/release-sh-apply-test.sh`
- the requirements are the same as the last run's
