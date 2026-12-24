## test-author — pass

- tests for DSTOKN-1, DSSEEN-1, DSDOCS-1, DSPDOC-1, DSWAIT-1, DSREQ-1, DSAUTO-1, DSWKRN-1, DSREF-1, DSDRY-1, DSCNT-1, DSPUBW-1, DSQOPN-1, DSQPUB-1, DSSEC-1, DSADR-1, DSPBLS-1, DSADOC-1, DSWIKI-1, DSHAND-1, DSCLSD-1, DSTIMO-1, DSOPNP-1, DSUNPB-1, DSMRGD-1, DSVERS-1, DSPCNT-1, DSHRUN-1, DSHFRC-1, DSWHLD-1, DSPHLD-1, DSGIVE-1, DSWGIV-1, DSSHPL-1

- the test files, and the requirements each covers:
- tests/integration/release-flow-test.sh — DSTOKN-1, DSSEEN-1, DSDOCS-1, DSWAIT-1, DSREQ-1, DSAUTO-1, DSWKRN-1, DSCLSD-1, DSTIMO-1, DSMRGD-1
- tests/integration/release-publish-test.sh — DSPDOC-1, DSPUBW-1, DSSEC-1, DSPBLS-1, DSADOC-1, DSWIKI-1, DSHAND-1
- tests/integration/release-sim-runner-test.sh — DSREF-1, DSDRY-1
- tests/integration/release-lock-test.sh — DSCNT-1, DSQOPN-1, DSQPUB-1, DSVERS-1, DSPCNT-1, DSHRUN-1, DSHFRC-1, DSWHLD-1, DSPHLD-1, DSGIVE-1, DSWGIV-1, DSSHPL-1
- tests/integration/release-sim-gh-test.sh — DSOPNP-1, DSUNPB-1
- Each [code] requirement's test must fail on the code from before this change, and pass once the code is written.
