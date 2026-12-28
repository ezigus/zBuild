## lens-correctness — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LCDRY-1 finding, medium: A failed dry run writes to GitHub. The report step in the open-release-pr job runs on any failure, including a run started with dry_run true (by hand, from the Release or the weekly workflow). Prepare is skipped on a dry run, so no issue number has been handed on. The report therefore computes a version, opens a real "Release v<version>" issue if none exists, and comments the failure on it, although the run is releasing nothing and the weekly input promises "mutate nothing". The job's lock and unfinished-release steps are already skipped on a dry run. The publish job's report step is not affected, because that job never runs as a dry run. — ACCEPTED IF: a failed dry run opens no issue and comments on none, while a failed real release is still reported on its issue
