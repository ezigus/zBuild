# build notes (#2535)
- Code for all 9 steps is done. IAVERS-1 and IACLOS-1 fixed in release.yml (PR title = committed VERSION; report step prefers the prepared version).
- The release integration tests (issue, publish, report-failure, report-workflow, sim-runner, yml, lock, flow, sh-scheduled) pass.
- No test covers a validate/prepare count mismatch (test folders are read-only here); probed in scratch/build/probe*.sh, red before, green after.
- Records: scratch/build/build-reply.txt. Nothing left.
