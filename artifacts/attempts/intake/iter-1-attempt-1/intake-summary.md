## intake — pass

- 5 requirement(s): RQINST-1, RQINST-2, RQINST-3, RQINST-4, RQINST-5

- RQINST-1: `scripts/install-remote.sh` and its test are gone.
- RQINST-2: Nothing outside the legacy tree and the dated audits names `install-remote`.
- RQINST-3: Docs and ADRs no longer describe a second installer, and any rule a removed test enforced is still enforced by a test that remains.
- RQINST-4: `install.sh` behaves as before: its tests pass unchanged.
- RQINST-5: zBuild has one way to install: `install.sh`.
- note: RQINST is not in the issue's words: "zBuild has one way to install: `install.sh`." — kept as the model wrote it
