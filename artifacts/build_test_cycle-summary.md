## build_test_cycle — round 3

- design: skipped — nothing waits on it
- test-author: skipped — nothing waits on it
- build: pass — build_complete
- test: fail — 22110 of 22110 tests passed; the acceptance check failed: the acceptance check failed — config/event-schema.json (step DSSTEP-25) was put back to its old version on its own and every test still passed, so no test checks what this change does to it — add a test that fails without the change to it
- issue-acceptance: pass — judged the change against the issue: every requirement is met
