## lens-scope — pass

- found no low or medium or high or critical problem the change introduced that fails it

- LSDRYR-1 question: "any job of the release workflow fails" could include a failed dry run, which would then open or comment on a real release issue, or only runs that are making a release. The report step in both jobs runs on `failure()` whatever `inputs.dry_run` is; ASSUMED: every failed job reports, dry runs included — ACCEPTED IF: the issue says whether a failed dry run is reported on a release's issue
