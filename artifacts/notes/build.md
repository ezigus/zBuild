# build notes
Done: all plan steps (DSSTEP-1..14); every finding answered in scratch/build/build-reply.txt.
IARRUN-1: release.yml's "Refuse while an earlier release is unfinished" step (id unfinished) outputs that PR's version; the report step uses it first. No test in tests/ covers it (BUFIND raised, fix: design-part); scratch/build/probe-rerun.sh shows red->green.
All tests/integration/release-*-test.sh and the ADR lint pass. Nothing left.
