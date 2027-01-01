# build notes (#2660) — hand-off
State: the tree matches the current plan (13 steps). Code that no step asks for is removed: placeholder-write guard, stop/signal report (hook-call-once.sh, stage-stop.sh back to base), patch copy (merge-base.sh back to base), @-attachment disable and the other later hardening.
Checks: read-fence, read-redact, call-tools, call-hook, judge-tools, read-github-tool, router-permissions-deny, judge-base-code, sigpipe guard, fork budget, ADR Enforced-by lint pass.
Still failing, for the test author (not mine to edit): tests/unit/read-record-test.sh and read-stopped-test.sh (remove); judge-change-list, merge-base-default-branch, issue-acceptance, review-lens-report-merge-base-bundle tests and plugins/agent/review-lens/tests/review-lens-test.sh (base versions pass).
For design: the fence keeps a judge from opening the diff.patch that merge-base.sh falls back to (no step covers it).
tests/unit/read-fence-test.sh and read-redact-test.sh in the working tree are the restored author versions: leave them.
Records: scratch/build/build-reply.txt. Left for build: nothing.
