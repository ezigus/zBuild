## intake — pass

- 12 requirement(s): RQONE-1, RQLST-1, RQAGN-1, RQFLC-1, RQFPRE-1, RQCLS-1, RQSRCH-1, RQRPT-1, RQADR-1, RQADRT-1, RQRED-1, RQFAKE-1

- RQONE-1: Every weekly release has exactly one issue, titled `Release v<version>` with the version the release computes.
- RQLST-1: It lists the issues closed since the last release.
- RQAGN-1: Running the same release again uses that issue, however old it is; it never opens a second one.
- RQFLC-1: When any job of the release workflow fails, the release's issue gets a comment naming the failed job and linking to its run.
- RQFPRE-1: A failure that comes before the issue exists opens it first.
- RQCLS-1: Once the release is published, its issue is closed with a link to the release.
- RQSRCH-1: When GitHub cannot be searched, no second issue is opened, and the run says why.
- RQRPT-1: A report that cannot reach GitHub never replaces the job's own failure: the job still fails for its real reason.
- RQADR-1: **Amend ADR-048** (releases): each release's own issue, its title, what it lists, when it is closed, and failures reported on it.
- RQADRT-1: The amendment names its tests in ADR-048's Enforced by section.
- RQRED-1: Each outcome has a test that fails on today's code and passes with the change.
- RQFAKE-1: The tests replace GitHub with a fake `gh` that keeps the issues and comments written to it, since the release reads back what it wrote there; never a mock that answers with what the test's author assumed.
- note: line 1: not in the form: a record line is <id or code>: <state> — <text>; a field, <field>: <value>; a "| " line carries on the one above; leave out any sentence of your own — left out
- note: line 4: a finding has no field kind — left out
