# test-author notes (#2660)
State: every non-doc SPEC has a tagged assertion; TAREC-1..5 fixed (read-stopped-test.sh was too slow
on the old code: now retry: 0 + 8s limit, 36s on base code, every SPEC line printed, fails as intended).
Files: tests/unit/read-fence-test.sh (fence, allowed places, patch copy; near the 500-line limit),
tests/unit/read-redact-test.sh (masking, CLI version, killed check, reporting),
tests/unit/read-stopped-test.sh (stopped stages and maps), tests/lib/read-fence-fixture.sh
(stand-in claude). Supersedes checks (DSSUPR-6..10) updated. DSADRF-1, DSADRT-2 are doc: no test.
A copy of the base code is left at scratch/test-author/base.vxWC (hook refused its removal); not needed.
Answers written: /home/runner/work/_temp/zbuild-state/scratch/test-author/test-author-reply.txt
