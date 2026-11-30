# Design: serialize the release CHANGELOG write with flock (#1608)

## Decision summary
- Goal: two concurrent `_release_prepend_changelog` calls in one checkout must not lose or duplicate a section; a lock that cannot be had fails the release.
- Context: `scripts/release.sh` `_release_prepend_changelog` does check-then-write (idempotency grep, temp file, `mv`) with no lock, so concurrent callers race. ADR-041 makes `flock` (guarded by `zbuild_has_flock` in `scripts/lib/compat.sh`) the chokepoint for shared writes and says authoritative writers fail soft on timeout.
- Decision: take an exclusive `flock -w "$ZBUILD_CHANGELOG_LOCK_WAIT"` (seconds, default 30, the one variable) around the WHOLE read-check-write, idempotency grep included. Follows `core/state/atomic.sh` (`zbuild_has_flock`, `flock -w`, `error`, exit 1). No new lib: all inside `scripts/release.sh`.
- The lock is held with `exec {fd}>file` inside the function (not a `( ) 9>` subshell) so `_RELEASE_CHANGELOG_SKIPPED` is set in the caller's shell; the fd is closed on every return path.
- Lock file: `$(git -C <changelog dir> rev-parse --git-dir)/zbuild-changelog.lock`, always outside the working tree so `git status --porcelain` shows only the CHANGELOG. One lock for all versions (different versions rewrite the same file).
- Unlocked writes are allowed in exactly one case: `flock` is absent (ADR-041's fallback, RQLOCK-11). Every other case where the lock cannot be had fails closed, including a CHANGELOG outside any git checkout (no git dir, so no lock path): release-sh-test.sh T2 sandbox is brought into a git checkout by the test author instead (see supersedes).
- Fail closed in every case where the lock cannot be had: no git checkout, git fails for any other reason (safe.directory refusal, corrupt repo), the lock file cannot be opened, or the wait runs out. `error` names the lock (`zbuild-changelog.lock`, the full path when known, plus git's error text when git failed) and `exit 1` before any write: CHANGELOG byte-identical. This is an exception to ADR-041's fail-soft: a skipped changelog would ship a release without notes, and an unlocked write in a checkout risks a lost or duplicated section.
- No flock (`zbuild_has_flock` false): write unlocked. No warning is required or added.
- ADR-041 amendment: an "Amended" block (style of the existing 2026-10-24 one) recording the fail-closed exception, the variable `ZBUILD_CHANGELOG_LOCK_WAIT` and the lock path, and naming enforcing tests inline by file and SPEC tag. ADR-041 is in `config/adr-enforcement-baseline.txt`; the baseline is untouched.
- Outside assumptions: `flock` binary (checked via `zbuild_has_flock`; fallback unlocked); git dir (checked: any failure to find it fails clearly); the env variable is trusted operator input.
- Placement: lock handling stays inline in `_release_prepend_changelog` in `scripts/release.sh`, the only code file the issue's scope names, reusing the `core/state/atomic.sh` acquire pattern. `locked_state_update` is not a fit (state-file callback, fixed wait). release.sh was already over 500 lines before this change; splitting it is unrelated work.
- Existing tests `tests/integration/release-sh-test.sh`, `release-sh-apply-test.sh`, `release-sh-ship-idempotent-test.sh` must keep passing.
- Not touched (LMSCOP-1): `--ship` preflight, branch/tag collision handling, `release.yml` `concurrency:`.
- ABS: no closed set grows; no plugin dir, no wiki page.

```steps
- 1.1 Wrap the idempotency check, temp-file build and mv in `_release_prepend_changelog` in an exclusive `flock -w` on the git-dir lock file, wait set by ZBUILD_CHANGELOG_LOCK_WAIT, failing closed on timeout, an unopenable lock, or git failing in a real checkout, and writing unlocked only when flock is absent | areas: scripts/release.sh | serves: DSCLG-14, DSCLG-1, DSCLG-2, DSCLG-10, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-9, DSCLG-15, DSCLG-12, DSCLG-13
- 2.1 Add an amendment to ADR-041 recording the fail-closed exception, wait variable and lock path, and naming its enforcing tests inline | areas: docs/adr/ADR-041-flock-serialization-chokepoint.md | serves: DSCLG-5, DSCLG-6
```

```acceptance
DSCLG-1[code]: Two concurrent prepends of the same version leave exactly one section covers: RQLOCK-1, RQLOCK-5, RQLOCK-15
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for the same version run concurrently in one checkout
  Then: the CHANGELOG holds exactly one section for that version
  And: the earlier release section is still present
DSCLG-2[code]: Two concurrent prepends of different versions keep both sections, newest first covers: RQLOCK-2, RQLOCK-15
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for different versions run concurrently in one checkout
  Then: the CHANGELOG holds both new sections and the earlier one
  And: both new sections sit above the earlier section, the header is intact and no section is duplicated
DSCLG-3[code]: A lock timeout fails the release naming the lock covers: RQLOCK-3, RQLOCK-4, RQLOCK-8, RQLOCK-9, RQLOCK-10, RQLOCK-14, RQLOCK-19, RQLOCK-20, RQTEST-1
  Given: another process holds the lock file in the git dir, and ZBUILD_CHANGELOG_LOCK_WAIT is 0
  When: `_release_prepend_changelog` is called
  Then: it exits non-zero
  And: its output names the lock file
DSCLG-4[code]: A lock timeout leaves the CHANGELOG unchanged covers: RQLOCK-3, RQLOCK-14, RQLOCK-19
  Given: another process holds the lock file in the git dir, and ZBUILD_CHANGELOG_LOCK_WAIT is 0
  When: `_release_prepend_changelog` is called
  Then: the CHANGELOG is byte-for-byte unchanged
DSCLG-5[doc]: ADR-041 records that the release CHANGELOG writer fails closed on a lock timeout, as an exception to its "fail soft" rule, with its wait variable ZBUILD_CHANGELOG_LOCK_WAIT and lock path covers: RQADR-1, RQADR-3, RQADR-4, RQADR-5
DSCLG-6[doc]: ADR-041's amendment names its enforcing tests inline, by test file and SPEC tag covers: RQADR-2
DSCLG-7[code]: A successful call leaves only the CHANGELOG change in the working tree covers: RQLOCK-6, RQLOCK-7
  Given: a temp git repo with a committed CHANGELOG
  When: `_release_prepend_changelog` succeeds
  Then: `git status --porcelain` lists only the CHANGELOG
  And: the lock file zbuild-changelog.lock exists in the git dir
DSCLG-8[no-code]: Without flock the write still happens, unlocked covers: RQLOCK-11
  Given: `zbuild_has_flock` reports false
  When: `_release_prepend_changelog` is called
  Then: the section is written to the CHANGELOG and the call exits zero
DSCLG-14[code]: A write in a checkout whose git dir cannot be determined fails closed covers: RQLOCK-4, RQLOCK-19
  Given: a git checkout in which `git rev-parse` fails with an error other than "not a git repository"
  When: `_release_prepend_changelog` is called
  Then: it exits non-zero
  And: its output names the lock
  And: the CHANGELOG is byte-for-byte unchanged
DSCLG-12[code]: A set ZBUILD_CHANGELOG_LOCK_WAIT is the lock wait the call uses covers: RQLOCK-8
  Given: ZBUILD_CHANGELOG_LOCK_WAIT is 7
  When: `_release_prepend_changelog` is called
  Then: the lock wait the call uses is 7 seconds
  And: the call exits zero
DSCLG-13[code]: With ZBUILD_CHANGELOG_LOCK_WAIT unset the lock wait is 30 seconds covers: RQLOCK-8
  Given: ZBUILD_CHANGELOG_LOCK_WAIT is unset
  When: `_release_prepend_changelog` is called
  Then: the lock wait the call uses is 30 seconds
  And: the call exits zero
DSCLG-10[no-code]: The existing-section check runs inside the lock covers: RQLOCK-12
  Given: another process holds the lock and, while holding it, writes the section for version V into the CHANGELOG
  When: `_release_prepend_changelog` is called for V and the holder then releases the lock
  Then: the call exits zero and reports the section as skipped
  And: the CHANGELOG holds exactly one section for V
DSCLG-9[done]: An existing section is skipped, not rewritten, under the locked writer covers: RQLOCK-16, RQLOCK-17, RQLOCK-18 evidence: tests/integration/release-sh-ship-idempotent-test.sh
  Given: a CHANGELOG that already holds the section for version V
  When: `_release_prepend_changelog` is called for V
  Then: the call exits zero and reports the section as skipped
  And: the CHANGELOG is byte-for-byte unchanged
DSCLG-15[code]: A CHANGELOG outside any git checkout fails the release naming the lock covers: RQLOCK-4, RQLOCK-19
  Given: a CHANGELOG in a directory that is not inside a git repository, and flock is available
  When: `_release_prepend_changelog` is called
  Then: it exits non-zero
  And: its output names the lock
  And: the CHANGELOG is byte-for-byte unchanged
REMOVED: DSCLG-11 — the issue allows an unlocked write only without flock; a CHANGELOG outside a checkout cannot get its lock and now fails closed (DSCLG-15)
WIRING:
scripts/release.sh
```

```supersedes
tests/integration/release-sh-test.sh [T2 "non-dry-run DOES prepend"]: the sandbox CHANGELOG sits in a non-git temp dir, which now fails closed; the test must make the sandbox a git checkout so the write still happens
```

Note on WIRING: `_release_prepend_changelog` is called from the release flow in `scripts/release.sh`; restoring that file removes the lock, so DSCLG-1, 2, 3, 4, 7, 14 fail.

## Findings
- DSFND-24: fixed. The no-checkout unlocked exception is dropped: DSCLG-11 is REMOVED and DSCLG-15 makes it fail closed. Unlocked writes happen only without `flock`. release-sh-test.sh T2 is listed under supersedes (its sandbox must be a git checkout; the test file is in the issue's scope).
- Earlier findings keep their earlier answers.
