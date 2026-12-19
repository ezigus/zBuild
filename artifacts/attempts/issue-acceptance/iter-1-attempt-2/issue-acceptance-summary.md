## issue-acceptance — fail

- judged the change against the issue: 1 finding(s) — RQADR-1 unmet

- IAADRF-1 unmet about RQADR-1: The ADR edit breaks `tests/unit/docs-adr-structure-test.sh` [F6], and the test verdict is fail. The change adds a `## Amendment 2026-11-29 — origin's tip is the branch's own ref` section to `ADR-057-build-mode.md`. ADR-066 §1 allows only one form, and the check reports "an unexpected section: ## Amendment 2026-11-29". The amendment has to be written in the form the ADR structure allows. The Enforced by entry for the test must still pass `lint-adr-enforced-by.sh`. I did not check how other ADRs record amendments. — ACCEPTED IF: ADR-057's amendment names `zbuild_push_reconcile`, its Enforced by section names `tests/unit/git-remote-push-reconcile-test.sh`, and the ADR passes `docs-adr-structure-test.sh` [F6].
