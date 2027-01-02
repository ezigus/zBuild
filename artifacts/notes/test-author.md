# test-author notes (#2660)
State: every non-doc SPEC has a tagged assertion; no test finding left open (TACHCK-12 fixed: the
member-stage-name check in read-stopped-test.sh is untagged, DSSTEP-28 asks for it).
Files: tests/unit/read-fence-test.sh (fence, allowed places, patch copy; near the 500-line limit),
tests/unit/read-redact-test.sh (masking, CLI version, killed check, reporting),
tests/unit/read-stopped-test.sh (stopped stages and maps), tests/lib/read-fence-fixture.sh
(stand-in claude; answers --version from $RF_MOCK/version and version-rc, default 2.1.319).
Supersedes checks (DSSUPR-6..10) already updated. DSADRF-1 and DSADRT-2 are doc: no test.
Answers written: /home/runner/work/_temp/zbuild-state/scratch/test-author/test-author-reply.txt
