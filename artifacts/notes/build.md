# build notes
- DSSTEP-1..13 implemented and committed (HEAD). Nothing left to change within the design.
- One test case fails (re-run this try): DSUNPB-1 "once it is published another release is prepared" (tests/integration/release-sim-gh-test.sh). The other 7 cases in that file pass.
- Cause: Publish job in release.yml runs `release.sh --force` (patch default), so a hand-merged minor PR is published as a patch; next minor prepare has nothing to commit. No design step covers it: BUFIND-1 confirmed about DSSTEP-2 (fix: design-part), BUSTEP-13 not-mine.
- Records: scratch/build/build-reply.txt (written).
