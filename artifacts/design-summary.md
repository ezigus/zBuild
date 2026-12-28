## design — pass

- 21 SPEC(s): DSRISU-1, DSRLST-1, DSNOWN-1, DSNLIS-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFRP-1, DSRYML-1, DSRYMP-1, DSSCHP-1, DSRFRO-1, DSCADN-1, DSRFAK-1, DSRFRX-1, DSADRM-1, DSADEN-1, DSSRFR-1, DSMRGF-1

- DSRISU-1 (covers RQISS-1, RQRED-1): Preparing a release opens one issue titled with the release's version
- DSRLST-1 (covers RQLST-1, RQRED-1): The release's issue lists the issues closed since the last release
- DSNOWN-1 (covers RQCLS-1, RQRED-1): A week whose only closed issue is the last release's own is empty
- DSNLIS-1 (covers RQLST-1): An earlier release's own issue is not listed as work of the next release
- DSRRRN-1 (covers RQREU-1, RQRED-1): Running the same release again uses its issue
- DSROLD-1 (covers RQREU-1): A release's own issue is used however old or closed it is
- DSRSRF-1 (covers RQSRC-1, RQRED-1): A failed search for the release's own issue stops the preparation and opens no issue
- DSRCLS-1 (covers RQCLS-1, RQRED-1): Publishing closes the release's issue with a link to the release
- DSRCLF-1 (covers RQCLS-1): A release that is not published keeps its issue open
- DSRFRP-1 (covers RQFAIL-1, RQRED-1): A failed job is commented on the release's issue with its name and run link
- DSRYML-1 (covers RQFAIL-1): Each job of the release workflow reports its own failure
- DSRYMP-1 (covers RQFAIL-1): Every reporting job's token can write issues
- DSSCHP-1 (covers RQFAIL-1, RQISS-1): The weekly run lets its release jobs write issues
- DSRFRO-1 (covers RQPRE-1, RQRED-1): A failure before the issue exists opens it first
- DSCADN-1 (covers RQPRE-1, RQISS-1): An early failure opens the issue under the version of the run's cadence
- DSRFAK-1 (covers RQFAIL-1, RQREU-1, RQFAKE-1, RQRED-1): A failure after prepare is commented on the issue prepare opened, even while search does not show it yet
- DSRFRX-1 (covers RQKEEP-1, RQRED-1): A report that cannot reach GitHub leaves the job's own failure standing
- DSADRM-1 (covers RQADR-1): ADR-048 says each release has its own issue, with its title, what it lists (the issues closed since the last release, never another release's own issue), that such issues do not keep a week from being empty, when it is closed, and how failures are reported on it
- DSADEN-1 (covers RQAEN-1): ADR-048's Enforced by section names the tests of each release-issue statement
- DSSRFR-1 (covers RQSRC-1, RQRED-1): A failure report whose issue search fails opens no issue and says why
- DSMRGF-1 (covers RQFAIL-1, RQREU-1, RQRED-1): A failure while publishing a merged release is commented on the merged version's issue
