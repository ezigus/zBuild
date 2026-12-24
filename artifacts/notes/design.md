# design notes (#1602)
State: reply in scratch/design/design-reply.txt is complete; give the file as the answer. Nothing else left.
DSSTEP-14 stays (serves DSUNPB-1): release-sim-gh-test.sh's last [#1602/DSUNPB-1] assertion fails without it, and tests cannot change.
DSDECI-3 / DSSTEP-14 now framed as "a merge publishes the release its PR names" (RQREL-1); own checks DSCHCK-21/23 answered wrong with that evidence.
Do not re-add a separate hand-merged-cadence SPEC/decision (DSHCAD-1, DSDECI-14 removed after own checks).
Constraint: tests/integration/release-yml-test.sh counts the literal `release.sh --force` twice in release.yml.
