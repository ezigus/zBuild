## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQTEST-1 unmet

- IALINT-1 unmet about RQTEST-1: The change's own workflow test defines `_release_run`, a function `scripts/release.sh` defines. The repository's test-determinism lint refuses that as a stand-in, so `lint` exits 1 and the suite does not pass with the change, although this helper runs the workflow's real steps. — ACCEPTED IF: Each outcome has a test that fails on today's code and passes with the change.
