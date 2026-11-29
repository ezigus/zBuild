# Design: serialize the release CHANGELOG write with flock (#1608)

## Decision summary
- Goal: two concurrent `_release_prepend_changelog` calls in one checkout must not lose or duplicate a section; a lock that cannot be had fails the release.
- Context: `scripts/release.sh` `_release_prepend_changelog` does check-then-write (idempotency grep, temp file, `mv`) with no lock, so concurrent callers race. ADR-041 makes `flock` (guarded by `zbuild_has_flock` in `scripts/lib/compat.sh`) the chokepoint for shared writes and says authoritative writers fail soft on timeout.
- Decision: take an exclusive `flock -w "$ZBUILD_CHANGELOG_LOCK_WAIT"` (seconds, default 30, the one variable; digits-validated, else default) around the WHOLE read-check-write, idempotency grep included. Follows `core/state/atomic.sh` (`zbuild_has_flock`, `flock -w`, `error`, exit 1). No new lib.
- The lock is held with `exec {fd}>file` inside the function (not a `( ) 9>` subshell) so `_RELEASE_CHANGELOG_SKIPPED` is set in the caller's shell; the fd is closed on every return path.
- Lock file: `$(git -C <changelog dir> rev-parse --git-dir)/zbuild-changelog.lock`, always outside the working tree so `git status --porcelain` shows only the CHANGELOG. If git gives no git dir, the function fails closed with `error` and exit 1 before writing anything; no lock file is ever created in the working tree. One lock for all versions (different versions rewrite the same file).
- Timeout / unopenable lock: `error` naming the lock path and wait, `exit 1` before any write: CHANGELOG byte-identical. Fail closed, an exception to ADR-041's fail-soft: a skipped changelog would ship a release without notes.
- No flock (`zbuild_has_flock` false): write unlocked, as ADR-041's fallback says. No warning is required or added.
- ADR-041 amendment: an "Amended" block (style of the existing 2026-10-24 one) recording the fail-closed exception, the variable `ZBUILD_CHANGELOG_LOCK_WAIT` and the lock path, and naming enforcing tests inline by file and SPEC tag. ADR-041 is in `config/adr-enforcement-baseline.txt`; the baseline is untouched.
- Outside assumptions: `flock` binary (checked via `zbuild_has_flock`; fallback unlocked); git dir present and writable (else error, exit 1); the env variable is trusted operator input, validated.
- Existing tests `tests/integration/release-sh-test.sh`, `release-sh-apply-test.sh`, `release-sh-ship-idempotent-test.sh` must keep passing.
- Not touched (LMSCOP-1): `--ship` preflight, branch/tag collision handling, `release.yml` `concurrency:`.
- ABS: no closed set grows; no plugin dir, no wiki page.

```steps
- 1.1 Wrap the idempotency check, temp-file build and mv in `_release_prepend_changelog` in an exclusive `flock -w` on the git-dir lock file, wait set by ZBUILD_CHANGELOG_LOCK_WAIT, failing closed on timeout or when no git dir is found, and writing unlocked when flock is absent | areas: scripts/release.sh | serves: DSCLG-1, DSCLG-2, DSCLG-10, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-9
- 2.1 Add an amendment to ADR-041 recording the fail-closed exception, wait variable and lock path, and naming its enforcing tests inline | areas: docs/adr/ADR-041-flock-serialization-chokepoint.md | serves: DSCLG-5, DSCLG-6
```

```acceptance
DSCLG-1[done]: Two concurrent prepends of the same version leave exactly one section covers: RQLOCK-1, RQLOCK-5, RQLOCK-15 evidence: scripts/release.sh | mv "$tmp" "$path"
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for the same version run concurrently in one checkout
  Then: the CHANGELOG holds exactly one section for that version
  And: the earlier release section is still present
DSCLG-2[code]: Two concurrent prepends of different versions keep both sections, newest first covers: RQLOCK-2, RQLOCK-13, RQLOCK-15
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for different versions run concurrently in one checkout
  Then: the CHANGELOG holds both new sections and the earlier one
  And: both new sections sit above the earlier section, the header is intact and no section is duplicated
DSCLG-3[code]: A lock timeout fails the release naming the lock covers: RQLOCK-3, RQLOCK-4, RQLOCK-8, RQLOCK-9, RQLOCK-10, RQLOCK-14
  Given: another process holds the lock file in the git dir, and ZBUILD_CHANGELOG_LOCK_WAIT is 0
  When: `_release_prepend_changelog` is called
  Then: it exits non-zero
  And: its output names the lock file
DSCLG-4[code]: A lock timeout leaves the CHANGELOG unchanged covers: RQLOCK-3, RQLOCK-14
  Given: another process holds the lock file in the git dir, and ZBUILD_CHANGELOG_LOCK_WAIT is 0
  When: `_release_prepend_changelog` is called
  Then: the CHANGELOG is byte-for-byte unchanged
DSCLG-5[doc]: ADR-041 records that the release CHANGELOG writer fails closed on a lock timeout, as an exception to its "fail soft" rule, with its wait variable ZBUILD_CHANGELOG_LOCK_WAIT and lock path covers: RQADR-1, RQADR-3, RQADR-4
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
DSCLG-10[code]: The existing-section check runs inside the lock covers: RQLOCK-12
  Given: another process holds the lock and, while holding it, writes the section for version V into the CHANGELOG
  When: `_release_prepend_changelog` is called for V and the holder then releases the lock
  Then: the call exits zero and reports the section as skipped
  And: the CHANGELOG holds exactly one section for V
DSCLG-9[done]: The idempotent skip, release and apply flows keep their behaviour covers: RQLOCK-16, RQLOCK-17, RQLOCK-18 evidence: tests/integration/release-sh-ship-idempotent-test.sh
  When: the existing release tests run against the locked writer
  Then: they pass unchanged
WIRING:
scripts/release.sh
```

Note on WIRING: `_release_prepend_changelog` is called from the release flow in `scripts/release.sh`; restoring that file removes the lock, so DSCLG-2, 3, 4, 7, 10 fail.

## Findings
- DSFND-3: removed the warning from step 1.1 and the decision.
- DSFND-4: lock file is always in the git dir; with no git dir the call errors and exits 1, no dotfile fallback.
- DSFND-5: no-flock case writes unlocked, no warning.
- DSFND-6: DSCLG-4 now demands only the unchanged CHANGELOG.
- DSFND-7: DSCLG-8 no longer requires a warning.
- DSFND-8: DSCLG-8 is now [no-code]: the old code has no lock, so it already writes unlocked; what remains is a test of the no-flock case.

- TAFND-3: DSCLG-1 is now [done] (old code writes via unique temp + mv, so one section already); RQLOCK-12 moved to new [code] SPEC DSCLG-10, which fails on old code (check made before any lock).
