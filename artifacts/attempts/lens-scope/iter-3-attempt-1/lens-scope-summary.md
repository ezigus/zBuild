## lens-scope — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LSDRYR-1 question: "any job of the release workflow fails" could include a failed dry run, which would then open or comment on a real release issue, or only runs that are making a release. The report step in both jobs runs on `failure()` whatever `inputs.dry_run` is; ASSUMED: every failed job reports, dry runs included — ACCEPTED IF: the issue says whether a failed dry run is reported on a release's issue
- LSLKTO-1 finding, low: the change puts a new 60-second limit on the gh calls of the existing release lock, both taking it and giving it back, including every caller of those two functions in the release script and both workflow jobs. The issue asks for nothing about the release lock, no step of the plan asks for the limit (the lock step only lets the lock be named), and no test or ADR statement covers it. A slow GitHub answer that used to be waited for now fails the take or the give-back of the release lock — ACCEPTED IF: the release lock behaves as it did before, or the issue asks that its GitHub calls be time-limited
