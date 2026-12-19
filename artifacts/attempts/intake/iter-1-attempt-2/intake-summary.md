## intake — pass

- 3 requirement(s): RQREAD-1, RQTEST-1, RQADR-1

- RQREAD-1: `zbuild_push_reconcile` reads origin's tip only from the line whose ref is exactly `refs/heads/<branch>`, with no decoy before or after it.
- RQTEST-1: the test (`tests/unit/git-remote-push-reconcile-test.sh`) uses real git with a bare origin holding two decoy refs, one sorting before the branch's ref and one after. It fails on the current first-line read and on a last-line read.
- RQADR-1: ADR-057's amendment names this reader too, and its Enforced by section names the test.
- the requirements changed since the last run:
  - added: RQREAD-1 `zbuild_push_reconcile` reads origin's tip only from the line whose ref is exactly `refs/heads/<branch>`, with no decoy before or after it.
  - added: RQTEST-1 the test (`tests/unit/git-remote-push-reconcile-test.sh`) uses real git with a bare origin holding two decoy refs, one sorting before the branch's ref and one after. It fails on the current first-line read and on a last-line read.
  - added: RQADR-1 ADR-057's amendment names this reader too, and its Enforced by section names the test.
