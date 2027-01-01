## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQKEEP-1 unmet

- IARSN-1 unmet about RQKEEP-1: when GitHub does not answer the closed-issue listing for a new release issue in time, the call skips `_relissue_gh`, so the log says only that the issues cannot be listed, with an empty reason, and that the issue could not be opened; it does not say GitHub did not answer (change and test must change) — ACCEPTED IF: a report that cannot be made never changes the job's own result, and its log says why the report was not made, including when GitHub does not answer in time
