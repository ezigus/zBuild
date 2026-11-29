# Design: serialize the release CHANGELOG write with flock (#1608)

## Decision summary
- Goal: two concurrent `_release_prepend_changelog` calls in one checkout must not lose or duplicate a section; a lock that cannot be had fails the release.
- Context: `scripts/release.sh` `_release_prepend_changelog` does check-then-write (idempotency grep, temp file, `mv`) with no lock, so concurrent callers race. ADR-041 makes `flock` (guarded by `zbuild_has_flock` in `scripts/lib/compat.sh`) the chokepoint for shared writes and says authoritative writers fail soft on timeout.
- Decision: take an exclusive `flock -w "$ZBUILD_CHANGELOG_LOCK_WAIT"` (seconds, default 30, the one variable) around the WHOLE read-check-write, idempotency grep included. Follows `core/state/atomic.sh` (`zbuild_has_flock`, `flock -w`, `error`, exit 1). No new lib.
- The lock is held with `exec {fd}>file` inside the function (not a `( ) 9>` subshell) so `_RELEASE_CHANGELOG_SKIPPED` is set in the caller's shell; the fd is closed on every return path.
- Lock file: `$(git -C <changelog dir> rev-parse --git-dir)/zbuild-changelog.lock`, always outside the working tree so `git status --porcelain` shows only the CHANGELOG. If git says "not a git repository" (run with LC_ALL=C; the CHANGELOG is not inside a checkout, as in release-sh-test.sh's sandbox), there is no checkout to race in: the write runs unlocked, silently, and no lock file is created. If git fails for any OTHER reason in a real checkout (safe.directory refusal, missing git, corrupt repo), the write still runs unlocked but a status line on stderr says no lock was taken and why (the git error text): the fallback is never silent there. Fail-closed is not chosen for this case: the lock location is unknowable, and ADR-041's fallback is unlocked. Safe to assume: ADR-041's own fallback is unlocked, and release-sh-test.sh T2 needs it. One lock for all versions (different versions rewrite the same file).
- Timeout / unopenable lock: `error` naming the lock path and wait, `exit 1` before any write: CHANGELOG byte-identical. Fail closed, an exception to ADR-041's fail-soft: a skipped changelog would ship a release without notes.
- No flock (`zbuild_has_flock` false): write unlocked, as ADR-041's fallback says. No warning is required or added.
- ADR-041 amendment: an "Amended" block (style of the existing 2026-10-24 one) recording the fail-closed exception, the variable `ZBUILD_CHANGELOG_LOCK_WAIT` and the lock path, and naming enforcing tests inline by file and SPEC tag. ADR-041 is in `config/adr-enforcement-baseline.txt`; the baseline is untouched.
- Outside assumptions: `flock` binary (checked via `zbuild_has_flock`; fallback unlocked); git dir optional (else the write runs unlocked); the env variable is trusted operator input.
- Placement (BUFND-8, BUFND-9): `scripts/release.sh` is already over 500 lines (rule: files under 500), so the lock handling does not grow it: it goes in a new small lib `scripts/lib/release-changelog-lock.sh` (acquire: locate git dir, open fd, `flock -w`, fail closed or unlocked fallback; release: close fd), sourced by release.sh next to compat.sh, like `core/state/atomic.sh`'s pattern. release.sh gains only the calls. Splitting the rest of release.sh is unrelated work, not done here.
- Existing tests `tests/integration/release-sh-test.sh`, `release-sh-apply-test.sh`, `release-sh-ship-idempotent-test.sh` must keep passing.
- Not touched (LMSCOP-1): `--ship` preflight, branch/tag collision handling, `release.yml` `concurrency:`.
- ABS: no closed set grows; no plugin dir, no wiki page.

```steps
- 1.1 Add the lock lib: acquire the exclusive `flock -w` on the git-dir lock file (wait from ZBUILD_CHANGELOG_LOCK_WAIT, default 30), failing closed on timeout or an unopenable lock, unlocked when flock is absent or the CHANGELOG is not in a git checkout, with a stderr status line when git fails for another reason; and a release function | areas: scripts/lib/release-changelog-lock.sh | serves: DSCLG-14, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-11, DSCLG-12, DSCLG-13
- 1.2 Wrap the idempotency check, temp-file build and mv in `_release_prepend_changelog` in an exclusive `flock -w` on the git-dir lock file, wait set by ZBUILD_CHANGELOG_LOCK_WAIT, failing closed on timeout or an unopenable lock, and writing unlocked when flock is absent or the CHANGELOG is not in a git checkout, and warning on stderr when git fails for another reason | areas: scripts/release.sh | serves: DSCLG-14, DSCLG-1, DSCLG-2, DSCLG-10, DSCLG-3, DSCLG-4, DSCLG-7, DSCLG-8, DSCLG-9, DSCLG-11, DSCLG-12, DSCLG-13
- 2.1 Add an amendment to ADR-041 recording the fail-closed exception, wait variable and lock path, and naming its enforcing tests inline | areas: docs/adr/ADR-041-flock-serialization-chokepoint.md | serves: DSCLG-5, DSCLG-6
```

```acceptance
DSCLG-1[done]: Two concurrent prepends of the same version leave exactly one section covers: RQLOCK-1, RQLOCK-5, RQLOCK-15 evidence: scripts/release.sh | mv "$tmp" "$path"
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for the same version run concurrently in one checkout
  Then: the CHANGELOG holds exactly one section for that version
  And: the earlier release section is still present
DSCLG-2[code]: Two concurrent prepends of different versions keep both sections, newest first covers: RQLOCK-2, RQLOCK-15
  Given: a CHANGELOG with a header and one release section
  When: two `_release_prepend_changelog` calls for different versions run concurrently in one checkout
  Then: the CHANGELOG holds both new sections and the earlier one
  And: both new sections sit above the earlier section, the header is intact and no section is duplicated
DSCLG-3[code]: A lock timeout fails the release naming the lock covers: RQLOCK-3, RQLOCK-4, RQLOCK-8, RQLOCK-9, RQLOCK-10, RQLOCK-14, RQLOCK-19, RQTEST-1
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
DSCLG-11[no-code]: A CHANGELOG outside any git checkout is still written, unlocked, and no lock file appears covers: RQLOCK-11
  Given: a CHANGELOG in a directory that is not inside a git repository
  When: `_release_prepend_changelog` is called
  Then: the section is written and the call exits zero
  And: no zbuild-changelog.lock file is created in that directory
DSCLG-14[code]: An unlocked write caused by git failing in a real checkout says so covers: RQLOCK-11, RQLOCK-19
  Given: a git checkout in which `git rev-parse` fails with an error other than "not a git repository"
  When: `_release_prepend_changelog` is called
  Then: the section is written and the call exits zero
  And: a status line on stderr says no lock was taken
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
WIRING:
scripts/release.sh
```

Note on WIRING: `_release_prepend_changelog` is called from the release flow in `scripts/release.sh`; restoring that file removes the lock, so DSCLG-2, 3, 4, 7 fail.

## Findings
- BUFND-9 / RLRULES-2: fixed: lock handling moves to a new lib so release.sh (819 lines, already over 500) only gains calls; see Placement.
- RLSRE-2, RLSECURITY-1: fixed in the decision and new SPEC DSCLG-14: only "not a git repository" is silent; any other git failure writes unlocked with a stderr status line.
- BUFND-7: decided: the two cases are told apart by git's error text under LC_ALL=C; other failures warn, no fail-closed.
- BUFND-8: decided: inline, see Placement.
- DSFND-16: DSCLG-10 is now [no-code]: the old code already skips an existing section (its grep runs before any lock) and exits zero with one section; only a test is needed, which stays as a regression guard for the check staying correct under the lock.
- DSFND-13: dropped digit validation from the decision; only wait from the variable, default 30, passed to flock -w.
- DSFND-14, DSFND-15: DSCLG-12/13 Given now states only the setting; Then states the wait the call uses (7 / 30) and exit zero.
- DSFND-10: DSCLG-12 and DSCLG-13 now demand the wait value reaches `flock -w`: the set value, and 30 when unset. Observed with a recording flock stand-in, so no test waits on a clock; both fail on the old code, which never calls flock.
- DSFND-11, DSFND-12: the held-lock-released scenarios were the old code's behaviour (it skips on the existing section) and duplicated DSCLG-10; they are dropped. DSCLG-10 stays as the one such scenario.
- DSFND-3: removed the warning from step 1.1 and the decision.
- DSFND-4: lock file is always in the git dir; with no git dir the call errors and exits 1, no dotfile fallback.
- DSFND-5: no-flock case writes unlocked, no warning.
- DSFND-6: DSCLG-4 now demands only the unchanged CHANGELOG.
- DSFND-7: DSCLG-8 no longer requires a warning.
- BUFND-3: settled: no git dir means unlocked write (not fail closed), so release-sh-test.sh T2 reaches its assertions; new SPEC DSCLG-11. This supersedes DSFND-4's fail-closed choice.
- TEFND-2: WIRING stays scripts/release.sh; the old-file run passed because T2 aborted early on the fail-closed no-git case. With that fixed the tests reach DSCLG-2/3/4/7/10 and fail on the old file.
- TAFND-8: DSCLG-9 rewritten as one observable behaviour (repeat call for an existing version is skipped, CHANGELOG unchanged); the existing test files stay as evidence and as regression guards.
- DSFND-8: DSCLG-8 is now [no-code]: the old code has no lock, so it already writes unlocked; what remains is a test of the no-flock case.

- TAFND-3: DSCLG-1 is now [done] (old code writes via unique temp + mv, so one section already); RQLOCK-12 moved to new [code] SPEC DSCLG-10, which fails on old code (check made before any lock).
- REQ-CHANGE: RQLOCK-13 was removed (duplicate of RQLOCK-2), dropped from DSCLG-2. New RQLOCK-19 and RQADR-5 added to DSCLG-3/4 and DSCLG-5; RQTEST-1 (test first, red step) is a process rule covered by DSCLG-3, whose test must fail on the old code.
