## test-author — unusable

- 3 test file(s) hold its assertions (tests/unit/read-fence-test.sh, tests/unit/read-redact-test.sh, tests/unit/read-stopped-test.sh), 4 changed this try; 4 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/unit/read-fence-test.sh — DSABSL-1, DSTILD-1, DSDOTS-1, DSLINK-1, DSGREP-1, DSGLOB-1, DSEVRY-1, DSINSD-1, DSCOPY-1, DSTEST-1, DSOWNF-1, DSCLOS-1, DSTOKN-1, DSWEBS-1, DSGRTI-1, DSGRDD-1, DSGRLK-1, DSGBTI-1, DSGBDD-1, DSGBLK-1, DSGBPT-1, DSGRIN-1, DSGLIN-1, DSGRCP-1, DSGLCP-1, DSGRTF-1, DSGLTF-1, DSTKSR-1, DSWEBF-1, DSSCGR-1, DSSCGL-1, DSNTGR-1, DSPTCH-1, DSPTCH-2, DSPTCF-1
- tests/unit/read-redact-test.sh — DSMASK-1, DSGRPM-1, DSSAYS-1, DSFAIL-1, DSFSAY-1, DSGLBM-1, DSWHLD-1
- tests/unit/read-stopped-test.sh — DSKILL-1, DSSGNL-1, DSKLWH-1, DSSGWH-1, DSMPSG-1, DSMPWH-1
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
