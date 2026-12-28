## design — pass

- 14 SPEC(s): DSRISU-1, DSRLST-1, DSRRRN-1, DSROLD-1, DSRSRF-1, DSRCLS-1, DSRCLF-1, DSRFRP-1, DSRFRO-1, DSRFRX-1, DSRYML-1, DSRYMP-1, DSRADR-1, DSRFAK-1

- DSRISU-1 (covers RQRELI-1, RQPREP-1, RQFIND-1): A weekly release's prepare opens one issue titled `Release v<version>`
- DSRLST-1 (covers RQLIST-1): The release's issue lists the issues closed since the last release, one `- #<n> <title>` line each
- DSRRRN-1 (covers RQRELI-1, RQRELI-2): A rerun of the same release reuses its issue
- DSROLD-1 (covers RQFIND-1, RQFIND-2): The issue is found by its exact title among open and closed issues of any age
- DSRSRF-1 (covers RQFIND-3): A failed search stops prepare with a status line and opens no issue
- DSRCLS-1 (covers RQCLS-1, RQCLS-2): A successful `gh release create` closes the release's issue with a comment linking the release
- DSRCLF-1 (covers RQCLS-1): A failed `gh release create` leaves the release's issue open
- DSRFRP-1 (covers RQRPT-1, RQRPT-2): The failure report comments the job's name and the run's link
- DSRFRO-1 (covers RQRPT-1, RQRPT-2): The failure report opens the issue first when it does not exist yet
- DSRFRX-1 (covers RQEXIT-1): The failure report exits 0 when GitHub cannot be reached
- DSRYML-1 (covers RQYML-1): Each job of release.yml ends with a step that reports it when it failed
- DSRYMP-1 (covers RQYML-1): A reporting job's token can write issues
- DSRADR-1 (covers RQADR-1, RQADR-2): ADR-048 tells a reader that each release has its own issue: its title, what it lists, that publishing closes it, that failures are commented on it, and that its tests are named in Enforced by
- DSRFAK-1 (covers RQTEST-1): The failure report comments on the issue a prepare run opened, and opens no second one
