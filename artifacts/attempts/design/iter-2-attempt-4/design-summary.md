## design — pass

- 7 SPEC(s): DSONEI-1, DSTEST-1, DSDOCS-1, DSENFC-1, DSLIST-1, DSKEEP-1, DSABSN-1

- DSONEI-1 (covers RQINST-1, RQINST-5): Running the removed curl installer, scripts/install-remote.sh, finds no such script
- DSTEST-1 (covers RQINST-1): Running the removed installer's unit test finds no such test
- DSDOCS-1 (covers RQINST-3): ADR-023 tells a reader of one installer only: install.sh checks the required-software list, and there is no second script that checks it or repeats the Bash floor
- DSENFC-1 (covers RQINST-3): The ADR enforcement lint passes with ADR-023 and ADR-008 naming only tests that remain
- DSLIST-1 (covers RQINST-3): install.sh, where it cannot install gh itself, refuses to install without it, the rule the removed test held for the other installer
- DSKEEP-1 (covers RQINST-4, RQINST-5): install.sh installs as before
- DSABSN-1 (covers RQINST-2): A search of the repository for install-remote, leaving out the legacy tree and the dated audits, finds no match
