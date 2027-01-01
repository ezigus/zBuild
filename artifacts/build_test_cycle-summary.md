## build_test_cycle — round 2

- design: skipped — nothing waits on it
- test-author: skipped — nothing waits on it
- build: fail — scope_violation
- test: fail — 76 of 22004 tests failed; the acceptance check failed: the acceptance check failed — DSMASK-1/tests/unit/read-redact-test.sh: its test does not pass on the new code — the code or the test is wrong;assertion files were changed after their tests were written
- issue-acceptance: fail — judged the change against the issue: 3 finding(s) — RQREDA-1 unmet, RQPATH-1 unmet, IAXTST-1 (a part nothing asks for); notes: line 3: a finding's about is the id of one record; the reply asked again could not be used (RQREDA-1 has more than one finding about it), so the first was kept; 
