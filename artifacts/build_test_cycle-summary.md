## build_test_cycle — round 2

- design: pass — design_produced
- test-author: pass — changed 1 test file(s); acceptance assertions for 8 SPEC(s) from the design contract
- build: pass — build_complete
- test: fail — 9 of 991 tests failed; the acceptance check failed: the acceptance check failed — DSCLG-9: no assertion in the test files carries its tag — add one labelled with it; scripts/release.sh was put back to its old version and every test still passed, so it is not what runs the new behaviour — name the file whose code calls it, or write WIRING: none; DSCLG-2 (the file stopped after SPEC-10), DSCLG-3 (the file stopped after SPEC-10), DSCLG-4 (the file stopped after SPEC-10), DSCLG-7 (the file stopped after SPEC-10), DSCLG-10 (the file stopped after SPEC-10): its test never ran on the new code — an earlier step in its test file stops the file before the assertion, so it was not checked
- issue-acceptance: fail — judged the change against the issue: 3 requirement(s) not met or not sure
