## design — pass

- 6 SPEC(s): DSONEI-1, DSTEST-1, DSDOCS-1, DSENFC-1, DSLIST-1, DSKEEP-1

- DSONEI-1 (covers RQINST-1, RQINST-5): A clone of zBuild offers one installer, install.sh
- DSTEST-1 (covers RQINST-1): Running the removed installer's unit test finds no such test
- DSDOCS-1 (covers RQINST-2, RQINST-3): ADR-023 tells a reader of one installer only: install.sh checks the required-software list and there is no second script that checks it or repeats the Bash floor. Nothing at all outside the legacy tree and the dated audits names install-remote: no doc, ADR, script, test, config, workflow or any other file.
- DSENFC-1 (covers RQINST-3): The ADR enforcement lint passes with ADR-023 and ADR-008 naming only tests that remain
- DSLIST-1 (covers RQINST-3): install.sh, where it cannot install gh itself, refuses to install without it, the rule the removed test held for the other installer
- DSKEEP-1 (covers RQINST-4, RQINST-5): install.sh installs as before
