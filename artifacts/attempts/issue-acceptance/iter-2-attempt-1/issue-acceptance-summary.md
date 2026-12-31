## issue-acceptance — fail

- judged the change against the issue: 2 finding(s) — RQISS-3 unmet, RQCLS-1 unmet

- IAVERS-1 unmet about RQISS-3: publishing looks the issue number up in the Release PR titled with the version in `VERSION`. The workflow titles that PR with the version of the earlier validate step, while prepare recounts it (and titles the issue with the recount). An issue closed between the two steps, for instance during the docs regeneration, makes them differ. The publish job then finds no number in the description, and a failure report there opens a second issue. This rests on the unhandled assumption that the two counts agree. — ACCEPTED IF: "The issue's number is written in the Release PR's description; publishing and any rerun read it from there, so a release never opens a second issue and never looks for its issue by title."
- IACLOS-1 unmet about RQCLS-1: a hand-merged release whose PR title carries the validate step's version, different from `VERSION`, is published with its issue left open, because the lookup by that title finds no Release PR. — ACCEPTED IF: "Once the release is published, its issue is closed with a link to the release."
