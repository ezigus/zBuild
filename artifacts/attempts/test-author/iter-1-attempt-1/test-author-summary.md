## test-author — timed_out

- the call did not finish (router_timeout) — kept 3 test files it wrote, for the next attempt

- the test files, and the requirements each covers:
- tests/unit/read-fence-test.sh — DSEVRY-1, DSINSD-1, DSCOPY-1, DSTEST-1, DSOWNF-1, DSCLOS-1, DSTOKN-1, DSWEBS-1, DSNOJG-1, DSSENT-1, DSGRIN-1, DSGLIN-1, DSGRCP-1, DSGLCP-1, DSGRTF-1, DSGLTF-1, DSTKSR-1, DSWEBF-1
- tests/unit/read-redact-test.sh — DSMASK-1, DSGRPM-1, DSSAYS-1, DSFAIL-1, DSFSAY-1, DSGLBM-1, DSWHLD-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
