# test-author notes, #2660 — tests are complete
- tests/lib/read-fence-fixture.sh: stand-in claude runs the hooks the router writes into the call's settings.
- tests/unit/read-fence-test.sh: fence SPECs, including DSSENT (runs design's own stage code).
- tests/unit/read-redact-test.sh: DSMASK, DSGRPM, DSGLBM, DSFAIL, DSSAYS, DSFSAY, DSWHLD.
- DSADRR, DSADRT are doc: no test.
- Every non-doc SPEC tag is written out literally (the coverage gate greps for it: keep it that way).
- No open findings for test-author. Records answered in the reply file.
- TACHCK-1 fixed: loop + rc 124 returns 0 by design; the test checks loop.timeout_yield/router_timeout there. The worktree had no implementation when last run, so masking/event asserts fail there as expected.
