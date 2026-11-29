## issue-acceptance — fail

- judged the change against the issue: 1 requirement(s) not met or not sure

- see result
- answered: IAFND-1: done — the abort after SPEC-10 T2 is gone. `_release_prepend_changelog` now writes unlocked outside git (`if [[ -n "$_gd" ]]; then`), and the log shows the concurrent different-version test reaching its assertion and passing: "✓ [DSCLG-2] concurrent different-version prepends keep both sections above [1.0.0], header intact".
- answered: IAFND-2: done — it had the same cause as IAFND-1, and the newest-first test now runs and passes.
- answered: IAFND-3: wrong — only partly resolved. The no-git-dir failure is fixed and the other release and ship tests pass. The file still fails on the DSCLG-10 test, whose `ps -p` wait loop looks broken, and I could not confirm that. A failing test in the change's own test file has to be fixed in the test, so I refused RQLOCK-17 again under its own id.
