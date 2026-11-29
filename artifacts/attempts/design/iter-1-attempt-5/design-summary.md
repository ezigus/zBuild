## design — fail

- the design fails 1 check(s)

The findings are in design's result. This try is kept as the working copy for the next run; design.md is unchanged.
- answered: DSFND-3: done — I removed the warning from step 1.1 and from the decision. Without flock, the write now runs unlocked and nothing more is promised.
- answered: DSFND-4: done — the lock file is always `$(git rev-parse --git-dir)/zbuild-changelog.lock`, so it never sits in the working tree. I dropped the dotfile fallback. If git gives no git dir, the function errors and exits 1 before it writes anything.
- answered: DSFND-5: done — the no-flock case now writes unlocked, as ADR-041's fallback says, with no warning required.
- answered: DSFND-6: done — DSCLG-4 now requires only that the CHANGELOG is byte-for-byte unchanged on a lock timeout. The temp-file line is gone.
- answered: DSFND-7: done — DSCLG-8 now requires only that the section is written and the call exits zero. The warning line is gone.
