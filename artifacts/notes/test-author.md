# test-author notes, #2660 — tests complete for the current design parts
- tests/lib/read-fence-fixture.sh: stand-in claude runs the hooks the router writes into the call's settings.
- tests/unit/read-fence-test.sh: fence SPECs. Old copy is allowed to EVERY read-files call of a run that has one (DSCOPY/DSGRCP/DSGLCP, includes design's own call); DSSCGR, DSSCGL, DSNTGR added.
- tests/unit/read-redact-test.sh: DSMASK, DSGRPM, DSGLBM, DSFAIL, DSSAYS, DSFSAY, DSWHLD.
- DSADRR, DSADRT are doc: no test.
- Every non-doc SPEC tag is written out literally (keep it that way).
- Last run of read-fence-test.sh: 5 failures, all writing calls refused the copy. Expected until the change drops that condition (DSSTEP-5, DSSTEP-13); not a test bug.
- No open findings for test-author. Records answered in the reply file.
