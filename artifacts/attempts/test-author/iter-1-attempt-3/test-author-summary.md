## test-author — unusable

- 3 test file(s) hold its assertions (tests/unit/read-fence-test.sh, tests/unit/read-redact-test.sh, tests/unit/read-stopped-test.sh), 1 changed this try; 5 finding(s) about its assertions are open — the next try fixes them

- the test files, and the requirements each covers:
- tests/unit/read-fence-test.sh — DSABSL-2, DSTILD-2, DSDOTS-2, DSLINK-2, DSGREP-2, DSGRTI-2, DSGRDD-2, DSGRLK-2, DSGLOB-2, DSGBTI-2, DSGBDD-2, DSGBLK-2, DSGBPT-2, DSEVRY-2, DSNTGR-2, DSINSD-2, DSGRIN-2, DSGLIN-2, DSCOPY-2, DSGRCP-2, DSGLCP-2, DSTEST-2, DSGRTF-2, DSGLTF-2, DSOWNF-2, DSSCGR-2, DSSCGL-2, DSCLOS-2, DSPTCH-3, DSPTCH-4, DSPTCF-2, DSNGRP-1
- tests/unit/read-redact-test.sh — DSMASK-2, DSGRPM-2, DSGLBM-2, DSFAIL-2, DSSAYS-2, DSFSAY-2, DSWHLD-2, DSDIED-1, DSOLDC-1
- tests/unit/read-stopped-test.sh — DSKILL-2, DSKLWH-2, DSSGNL-2, DSSGWH-2, DSMPSG-2, DSMPWH-2
- Each [code] requirement's test must fail on the code from before this change, and pass with the change.
