## issue-acceptance — fail

- judged the change against the issue: 2 finding(s) — RQKEEP-1 unmet, IAPRT-1 (a part nothing asks for)

- IAWHY-1 unmet about RQKEEP-1: a gh call of the issue library that hits its time limit is ended without printing anything, so the log says only that the issue could not be opened, reported on or closed, not why — ACCEPTED IF: a report that cannot be made never changes the job's own result, and its log says why the report was not made, including when GitHub does not answer in time
- IAPRT-1 unasked about BUSTEP-1: the change puts the new four-minute time limit on the release notes' merged pull request listing, which is not part of any release issue operation, and no requirement asks for it — ACCEPTED IF: the change without it
