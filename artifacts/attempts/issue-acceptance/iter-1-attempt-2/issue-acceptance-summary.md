## issue-acceptance — fail

- judged the change against the issue: 2 finding(s) — RQAEN-1 unmet, RQFAKE-1 unmet

- IAAENT-1 unmet about RQAEN-1: The amendment states two behaviours that none of its named tests checks: that no listed title can mention anyone, and that `ZBUILD_RELEASE_MAINTAINER` names the maintainer. No listed test seeds a title with `@` or sets that variable (they only unset it), so removing either behaviour leaves them green — ACCEPTED IF: "The amendment names its tests in ADR-048's Enforced by section", with a named test for each of these two statements.
- IAFAKE-1 unmet about RQFAKE-1: The ship release test still has a mock answer the release-issue lookup. It hands `issue list` to the fake only when the call holds `in:title`, which `release_issue_find` never sends (it lists by `--assignee`). So `--ship` prepare and publish create the issue in the fake but read back the mock's hand-written list, and publish never finds the issue it opened — ACCEPTED IF: "The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed."
