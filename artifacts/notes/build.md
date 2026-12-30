# build notes (#2535)
- All plan steps (DSSTEP-1..16) implemented and committed; no code left to write. build-reply.txt holds the answers.
- One failing check: DSCLSG-1 "no longer carries the claim label" in release-report-failure-test.sh. The test is wrong (looks before the claim is released); a scratch copy that waits for the label passes 61/61. Raised against TATEST-3, fix: test.
- LPLIST-1 answered not-mine (fakes cannot answer an uncapped since-bounded listing).
