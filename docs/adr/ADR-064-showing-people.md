# ADR-064 — Showing people: the status comment, the end report and the PR body

**Status:** Live
**Design:** Engine → Showing people

What people see of a run. Everything is drawn from the saved records and the stages' output files.

## Decision

### §1 — One renderer

One helper, `scripts/lib/record-render.sh`, draws records for every place people see them: markdown for the status comment and the PR body (HTML and markdown marks escaped; nothing GitHub would link left whole: `@`, `#`, URLs), and plain text for the terminal. Secrets are masked first, with the secret scan's own patterns. An id is shown only once a saved copy holds it; until then it reads `new <kind>`.

### §2 — One live status comment per run

A sidecar the runner starts and reaps reads the run's events and the stages' outputs and edits one comment on the issue in place; it writes nothing the engine reads. The comment is created once and found again by its marker line after a resume. Its first visible line is a heartbeat with the time, in Eastern time, and the run's ceiling. Nothing is posted when `ZBUILD_STATUS_COMMENT=0`, `NO_GITHUB=true`, the run has no issue, `gh auth status` fails, or origin is not a github.com repository. The comment is advisory: every GitHub failure is one line in `status-comment.log`, and the run goes on. A comment holds at most 60,000 bytes; a run with more is split into parts, each its own comment, the newest carrying the run's header.

### §3 — Rows

- One row per stage try, newest first, each its own paragraph. A stage nothing woke reads "skipped — nothing waits on it"; one not run because what it requires failed says so; a map's stages each have a row, followed by the group's. The group's row reads incomplete when a stage in it did not finish, failed when one failed by the one rule for failed (ADR-021 §3), and finished only otherwise (its `map.group.complete` verdict: incomplete, failed or pass); a stage's own pass or fail is never read.
- A try's word follows the one rule for failed (ADR-021 §3): a try that broke keeps its own word; otherwise "failed — waiting on it: <ids>" when something open waits on its stage; otherwise "finished". A stage's own pass or fail is never shown.
- Counts are of records, never of failing stages: "<open> of <all> records open". Each open record is listed with the stage it waits on, by its id. An open question only the issue's author can settle (its fix names a kind, or it is about a record, made by a stage marked `stops_run`: the issue's own words) is flagged **needs you: edit the issue** beside its id, on its row and in the questions section; a question closed is not. Any other open finding is flagged so by its fix alone (a kind such a stage makes), never by what it is about. A question still waits on no one and fails no run (ADR-068 §1). A finding that left open while a not-required answer to it stood is listed too, in its state, flagged **needs you: the issue does not ask for this**: whether it is asked for is the author's call (ADR-068 §4). Records restored from an earlier run are shown like the run's own.
- A row's summary is kept as it was when the row last closed (`status-comment-rows.json`).

### §4 — The end of the run

- The end report lists every record not done and which stage each waits on.
- The stop line says what must change, in plain words, naming no stage, with the open items under it; it never drops the engine's own reason. A stage out of tries also says why its last try failed, in the reason its output gives. A run refused for a claim says it did not start.
- A run stops before GitHub's job limit does: at 345 minutes.
- A run that handed delivery off shows **delivering**, naming the holder of its claim. Post-run finishes this run's comment, never one that names another run as holder, and releases a claim held for delivery only while the newest comment naming a holder names this run.

### §5 — The pull request

The PR body lists the findings left open first, then the notes under one heading per reason (already there before this change, below the bar, no bar set), then the questions. When the pull request opens, one comment on the PR and one on the issue list the review findings left open and the questions, once; a PR updated by a later run gets no new comment.

## Why

A person reads what the records say, drawn one way everywhere, so what is shown can never disagree with what the engine decided.

## Enforced by

- §1 → `tests/unit/record-render-test.sh`; `tests/unit/record-render-secrets-test.sh`; `tests/unit/records-saved-copy-test.sh`
- §2 → `tests/unit/run-status-comment-gh-test.sh` SPEC-4; `tests/unit/run-status-comment-pages-test.sh` P4, P5; `tests/unit/run-status-comment-heartbeat-test.sh`; `tests/integration/run-status-comment-runner-test.sh` SPEC-3; `tests/unit/runner-status-comment-hook-test.sh` SPEC-4
- §3 → `tests/unit/run-status-comment-render-test.sh` SPEC-9; `tests/unit/status-row-findings-test.sh` (W20–W25: the needs-you flag, on the row and in the questions section; W27: a finding by its fix alone); `tests/unit/status-row-records-words-test.sh`; `tests/unit/run-status-retry-row-test.sh`; `tests/integration/map-members-reported-test.sh`; `tests/unit/not-required-answer-test.sh` NR4, NR13
- §4 → `tests/unit/run-open-items-test.sh` R5; `tests/unit/claim-held-for-delivery-test.sh` HD5, HD7, HD8; `tests/unit/run-stop-names-blocker-test.sh`; `tests/integration/stage-stop-names-cause-test.sh`; `tests/unit/ci-stop-before-github-test.sh`
- §5 → `plugins/tool/pr-delivery/tests/pr-open-body-test.sh`; `plugins/tool/pr-delivery/tests/pr-open-unsettled-test.sh`
