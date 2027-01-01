## build_test_cycle — round 3

- design: pass — design_produced
- test-author: pass — 3 test file(s) hold its assertions (tests/unit/read-fence-test.sh, tests/unit/read-redact-test.sh, tests/unit/read-stopped-test.sh), 2 changed this try; acceptance assertions for 48 SPEC(s) from the plan's SPECs
- build: pass — build_complete
- test: fail — 1 of 3103 tests failed; the acceptance check failed: the acceptance check failed — config/file-size-always-shrink.txt (step DSSTEP-12) was put back to its old version on its own and every test still passed, so no test checks what this change does to it — add a test that fails without the change to it
- issue-acceptance: fail — judged the change against the issue: 2 finding(s) — RQREDA-1 unmet, RQOUTS-1 unmet
