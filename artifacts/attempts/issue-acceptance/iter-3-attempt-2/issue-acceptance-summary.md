## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQPRE-1 unmet

- IAPRE-1 unmet about RQPRE-1: A release failure that happens before the issue exists does not open it when the issue's body cannot be built, even with GitHub reachable. With a `release.maintainer` that is not a GitHub login, `release.sh` prepare fails in `release_issue_ensure`; the failure report calls the same function, fails the same way and only warns. The same happens when the closed-issue list cannot be read in full. Nothing is opened or commented on, so nobody is told. An existing issue still gets the comment without a mention, but no test covers a failure with no issue and an unbuildable body. — ACCEPTED IF: A failure that comes before the issue exists opens it first.
