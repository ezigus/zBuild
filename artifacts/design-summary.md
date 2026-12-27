## design — pass

- 13 SPEC(s): DSRISU-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFRP-1, DSRFRO-1, DSRFRX-1, DSRYML-1, DSRYMP-1, DSRADR-1, DSRENF-1

- DSRISU-1 (covers RQBEH-1, RQTITL-1, RQLIST-1, RQPREP-1, RQTEST-1): Preparing a release opens one issue titled Release v<version> that lists the issues closed since the last release
- DSRRRN-1 (covers RQONC-1, RQBEH-1): A rerun of the same release reuses its issue
- DSROLD-1 (covers RQTITL-2): An old, closed issue with the title is found and reused
- DSRSRF-1 (covers RQTITL-3): A search that fails stops prepare with a status line and opens no issue
- DSRCLS-1 (covers RQCLOS-1, RQBEH-3): Publishing closes the release's issue after gh release create succeeds
- DSRCLF-1 (covers RQCLOS-1, RQBEH-3): A failed gh release create leaves the issue open
- DSRFRP-1 (covers RQRPT-1, RQBEH-2): The failure report comments the job name and the run link on the release's issue
- DSRFRO-1 (covers RQRPT-1, RQBEH-2): The failure report opens the issue first when it does not exist yet
- DSRFRX-1 (covers RQRPT-2): The failure report exits 0 when GitHub cannot be reached
- DSRYML-1 (covers RQWFLW-1): When a job of the release workflow fails, the release's issue gets a comment naming that job; when the job succeeds, no report is made.
- DSRYMP-1 (covers RQWFLW-1): The token of each job that opens or comments on the release's issue can write issues.
- DSRADR-1 (covers RQADR-1): ADR-048 tells a reader how each release's own issue works
- DSRENF-1 (covers RQADR-2): ADR-048's Enforced by section names the tests of the release issue
