# Test stage summary

- failed: tests/integration/release-issue-publish-test.sh, tests/integration/release-issue-test.sh, tests/integration/release-report-failure-test.sh
- verdict: fail
- passed: 21828
- failed: 55
- exit_code: 1

## Failing files

- tests/integration/release-issue-publish-test.sh — [#2535/DSCLOS-1] the Release PR's description names the retitled issue — expected: 1, got: 0 (and 11 more failing tests in this file)
- tests/integration/release-issue-test.sh — [#2535/DSOPEN-1] preparing opened exactly one issue, titled 'zbuild v1.0.1.5' — expected: 1:1, got: 0:1 (and 26 more failing tests in this file)
- tests/integration/release-report-failure-test.sh — [#2535/DSFAIL-1] the issue's comment names the failed job — output missing pattern: open-release-pr|Open Release PR (and 15 more failing tests in this file)

## Failing tests

```
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSCLOS-1] the Release PR's description names the retitled issue | expected: 1, got: 0
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSCLOS-1] publishing passes and the issue is closed | expected: 0:CLOSED, got: 1:
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSCLOS-1] it holds a comment linking the published release | output missing: not published
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSCLAU-1] publishing passes and the issue is closed | expected: 0:CLOSED, got: 1:
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSCLAU-1] with a link to the release | output missing: not published
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSHAND-1] the Release PR's description names the retitled issue | expected: 1, got: 0
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSHAND-1] the issue was open and is now closed | expected: OPEN:0:CLOSED, got: :1:
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSHAND-1] it holds a comment linking the published release | output missing: not published
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSNOCC-1] the publish step passes | expected: 0, got: 1
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSNOCC-1] the release is published | output missing: /releases/tag/v1.0.1.5
failed | tests/integration/release-issue-publish-test.sh | [#2535/DSNOCC-1] the log says why the issue was not closed | output missing: 403
failed | tests/integration/release-issue-publish-test.sh | tests/integration/release-issue-publish-test.sh | exited 11:   ✗ [#2535/DSHAND-1] the Release PR's description names the retitled issue ⏎   ✗ [#2535/DSHAND-1] the issue was open and is now closed ⏎   ✗ [#2535/DSHAND-1] it holds a comment linking the published release ⏎   ✗ [#2535/DSNOCC-1] the publish step passes ⏎   ✗ [#2535/DSNOCC-1] the release is published ⏎   ✗ [#2535/DSNOCC-1] the log says why the issue was not closed
failed | tests/integration/release-issue-test.sh | [#2535/DSOPEN-1] preparing opened exactly one issue, titled 'zbuild v1.0.1.5' | expected: 1:1, got: 0:1
failed | tests/integration/release-issue-test.sh | [#2535/DSOPEN-1] its title is the name the GitHub Release is given | expected: zbuild v1.0.1.5, got: 
failed | tests/integration/release-issue-test.sh | [#2535/DSSCHD-1] the run opens an issue titled with the release's name | expected: 0:1, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSLIST-1] the body names #101, closed since the tag | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSLIST-1] the body names #102, closed since the tag | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSLIST-1] one issue is opened and does not name #90 | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSLIST-1] one issue is opened and does not name #91 | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSLIST-1] a list too long for titles still names every issue | expected: 1:0, got: 0:300
failed | tests/integration/release-issue-test.sh | [#2535/DSMENT-1] the body @mentions the configured user | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSMENT-1] the issue has no assignee | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSOWNR-1] config none: the body @mentions the owner | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSOWNR-1] config none: the issue is opened with no assignee | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSOWNR-1] config otherkeys: the body @mentions the owner | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSOWNR-1] config otherkeys: the issue is opened with no assignee | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSNOMN-1] the issue is opened and the step passes | expected: 0:1, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSNOMN-1] its body says no maintainer identified | output missing: no maintainer identified
failed | tests/integration/release-issue-test.sh | [#2535/DSPRNO-1] the run opened an issue | output missing pattern: ^[0-9]+$
failed | tests/integration/release-issue-test.sh | [#2535/DSPRNO-1] its description holds the line 'Release issue: #<n>' | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | [#2535/DSRRUN-1] the first run opened one issue and the rerun none | expected: 1:1, got: 1:2
failed | tests/integration/release-issue-test.sh | [#2535/DSRRUN-1] what the rerun reports goes to the issue the description names | output missing: https://github.example/acme/widgets/actions/runs/987654
failed | tests/integration/release-issue-test.sh | [#2535/DSRRUN-1] no second issue is opened for the named release | expected: 0:1:1, got: 1:1:1
failed | tests/integration/release-issue-test.sh | [#2535/DSTTLE-1] a newly opened one, not the older | expected: 1:2, got: 1:1
failed | tests/integration/release-issue-test.sh | [#2535/DSOMIT-1] the earlier release's issue is there and closed | expected: CLOSED, got: 
failed | tests/integration/release-issue-test.sh | [#2535/DSOMIT-1] the later issue does not name the earlier release's issue | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSOMIT-1] nor an older one titled like a release | expected: 1:0, got: 0:0
failed | tests/integration/release-issue-test.sh | [#2535/DSOMIT-1] a title that only starts like a release's is listed | expected: 1, got: 0
failed | tests/integration/release-issue-test.sh | tests/integration/release-issue-test.sh | exited 26:   ✗ [#2535/DSRRUN-1] no second issue is opened for the named release ⏎   ✗ [#2535/DSTTLE-1] a newly opened one, not the older ⏎   ✗ [#2535/DSOMIT-1] the earlier release's issue is there and closed ⏎   ✗ [#2535/DSOMIT-1] the later issue does not name the earlier release's issue ⏎   ✗ [#2535/DSOMIT-1] nor an older one titled like a release ⏎   ✗ [#2535/DSOMIT-1] a title that only starts like a release's is listed
failed | tests/integration/release-report-failure-test.sh | [#2535/DSFAIL-1] the issue's comment names the failed job | output missing pattern: open-release-pr|Open Release PR
failed | tests/integration/release-report-failure-test.sh | [#2535/DSFAIL-1] and links its run | output missing: https://github.example/acme/widgets/actions/runs/987654
failed | tests/integration/release-report-failure-test.sh | [#2535/DSPFAL-1] the merged Release PR's description names the retitled issue | expected: 1, got: 0
failed | tests/integration/release-report-failure-test.sh | [#2535/DSPFAL-1] that issue's comment names the failed job | output missing pattern: Publish Release|(^|[^A-Za-z-])publish([^A-Za-z-]|$)
failed | tests/integration/release-report-failure-test.sh | [#2535/DSPFAL-1] and links its run | output missing: https://github.example/acme/widgets/actions/runs/987654
failed | tests/integration/release-report-failure-test.sh | [#2535/DSPFAL-1] no other issue is opened |

[truncated]

## The checks of this run
- the acceptance check failed: the acceptance check failed — DSOPEN-1/DSSCHD-1/DSLIST-1/DSMENT-1/DSOWNR-1/DSNOMN-1/DSNOMF-1/DSPRNO-1/DSRRUN-1/DSKEEP-1/DSTTLE-1/DSFAIL-1/DSPFAL-1/DSCKOU-1/DSPRIS-1/DSCLOS-1/DSCLAU-1/DSHAND-1/DSNOCC-1/DSOMIT-1/DSPUBF-1/tests/integration/release-issue-test.sh/tests/integration/release-issue-test.sh: its test does not pass on the new code — the code or the test is wrong
