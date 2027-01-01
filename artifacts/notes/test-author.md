# test-author notes, #2660 — tests complete; TACHCK-2..5 fixed and verified by running
- tests/lib/read-fence-fixture.sh: stand-in claude runs the hooks the router writes into the call's settings.
- tests/unit/read-fence-test.sh (491 lines, keep under 500): fence SPECs and DSPTCH-1/2, DSPTCF-1.
- tests/unit/read-redact-test.sh: DSMASK, DSGRPM, DSGLBM, DSFAIL, DSSAYS, DSFSAY, DSWHLD.
- tests/unit/read-stopped-test.sh: DSKILL, DSKLWH, DSSGNL, DSSGWH, DSMPSG, DSMPWH. About 100 s.
- DSSUPR-1..5 checks are updated to the scratch copy.
- DSADRR, DSADRT, DSADRP are doc: no test.
- Failing now only for unbuilt or wrong code: DSSTEP-14 (patch copy), DSSTEP-15/16 (stopped reports), DSMASK escaped-quote tail in secret-patterns.sh.
- Reply file written; ends LOOP_COMPLETE.
