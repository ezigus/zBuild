## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQTEST-1 unmet

- IAREPT-1 unmet about RQTEST-1: The change's test file `release-report-failure-test.sh` defines its own `_report` function. `_report` is already a function in our own code, and `lint-test-determinism` flags that as a stand-in for the project's own code. `npm run lint` therefore exits 1, the test verdict is fail, and the suite cannot be called green with this test in it. I did not trace the failure further. — ACCEPTED IF: `gh` is replaced only through the fake reached by `ZBUILD_GH_CMD`, and the failure-report tests pass `npm run lint` with no stand-in for our own code.
