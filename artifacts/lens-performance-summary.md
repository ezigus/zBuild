## lens-performance — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LPREPO-1 finding, low: Every time the release needs the maintainer's name it starts another `gh repo view`, a network call for a value that cannot change within a run; `release.yml` does not set `ZBUILD_RELEASE_REPO`, and the answer is taken in subshells so it is never kept. It happens in `_rn_fetch_issues` (the empty-week count, the release notes, the coverage check and the new issue's list), `release_issue_find` (up to twice in `release_issue_ensure`, once more at publish) and `release_issue_open`. `release_issue_since` also repeats the last-tag lookup that `_release_run` has just made. — ACCEPTED IF: giving each release its own issue does not repeat lookups of the repository or the last tag that one run has already made
