# design notes #2535
Answer written (complete) to scratch/design/design-reply.txt: changes over the plan in Records (fixes DSCHCK-3/4/5, requirement holds).
Facts: branch holds an earlier build that conflicts with the issue (title `Release v`, assignee recognition, issue lock ref).
Release workflow mark = ZBUILD_RELEASE_LOCK_HELD=1 (set only by release.yml lock steps). GITHUB_RUN_ID is set in every workflow, so it is not the mark.
Test author must set ZBUILD_RELEASE_LOCK_HELD=1 where an issue is expected, unset where none is.
Left: nothing.
