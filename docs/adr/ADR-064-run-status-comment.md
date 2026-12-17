# ADR-064 — One live run-status comment per run

**Status:** Proposed (2026-09-18); amended 2026-12-17 (#2754: the open items read every stage's one output file); amended 2026-12-14 (audit D: a row `skipped — nothing waits on it`; the reused row gone); amended 2026-12-13 (audit C4: a row says what the records say — failed or finished, open records, records counted, restored records files shown); amended 2026-12-04 (#2677: a stage's records that cannot be written are said in zb_rec_status_line's words)
**Amended:** 2026-11-29 (#2663) — a run that hands its PR off shows **delivering** and keeps its holder line until post-run finishes it; post-run finishes this run's comment, never another run's (§4; see the amendment below). 2026-11-28 (#2534) — a run refused for a claim ends "did not start" (§4; see the amendment below). 2026-11-27 (#2640) — a member a requirement held back has its own row; a try the engine did not run again says why (§4; see the amendment below). 2026-11-26 (#2627) — a row shows every finding its try wrote, from each of the stage's results (§4). 2026-11-24 (#2607) — a reason the stop line has no words for is shown as written; the end-of-run steps take no stage's row (§4). 2026-11-22 (#2586) — the header of a run that ended says why and names each blocker; the open items are read from every stage's result (§4; see the amendment below).
**Amended:** 2026-11-06 (#2480) — a row shows what a stage said as text, names the round of every loop it is in, and says each finding once (§4; see the amendment below).
**Amended:** 2026-10-14 (#2378) — the open items list only results this run wrote. Hydrate restores an earlier run's results with their saved times; one older than this run's start belongs to a stage that did not run this time, and is left out. *(Audit C4, 2026-12-13: a restored records file is not left out — the done rule reads it.)*
**Amended:** 2026-10-31 (#2439) — each try of a stage the engine runs again has its own row (see the amendment below).
**Amended:** 2026-10-28 — nothing a stage reported is cut, and a run that outgrows one comment continues in the next (§4, §6; see the amendment below).
**Issue:** #2131
**Keeper:** e-1 (KEEPERS §E — live-updating GitHub comment, PATCH, atomic id)
**Amends:** ADR-010 §3 (the `gh-pr-comment` destination row), ADR-015 (References — per-stage `gh_comment` capture is a separate surface and unchanged)
**Related:** ADR-055 §9 (stage summaries), ADR-058 (write boundary), ADR-059 (issue-vs-run keying)

## Context

A daemon run takes 2–6 hours and the issue shows nothing between the start
and the completion comment. Runs 35184719395 and 35208118931 (2026-09-17)
took 3h09m each; the only issue-visible trace was the final
"aborted: LLM rate-limited" line. Reading what happened meant opening the job
log or the state branch.

Three comment paths existed and none was live: the daemon's post-run
`gh issue comment` (one new comment per run, after the fact); ADR-015's
per-stage `gh_comment` capture destination (one comment per stage capture, off
in every shipped template); `review-report`'s PR attach. The legacy engine had
the thing itself — `pipeline-github.sh:97-135`, one comment per run mutated
via PATCH with the id persisted atomically — and KEEPERS §E said "lift
verbatim".

Two constraints shaped where it lives:

- It must work for a run launched **locally** (`zbuild pipeline start
  --issue N`, the operator's `gh auth`) and in **CI** (the daemon workflow's
  job-level `GITHUB_TOKEN`). One code path, or one of them rots.
- The engine must not render GitHub markdown on the stage hot path, and a
  GitHub failure must never change a run's exit status.

## Decision

**A sidecar process, spawned and reaped by the runner, that reads
`events.jsonl` and edits one comment in place.**

1. **Process model.** `core/pipeline/runner.sh` starts
   `scripts/lib/run-status-comment.sh` right after the events path is fixed
   and before the issue lock (so the sidecar never inherits the lock fd), and
   reaps it in the EXIT trap — on the normal path at the `_runner_ended`
   return (after `pipeline.end` and the always-run stages are on disk) and as
   the last statement of the abnormal path (after `pipeline.aborted`). The
   engine knows how to start and stop an observer; it never knows what the
   observer renders. The job-control signal walk exempts the sidecar so its
   final render is not cut by the 1 s KILL backstop.

2. **Reader, not writer.** The sidecar polls `events.jsonl` (size change →
   re-render), reads `stage-inputs/<stage>.json`, the stage's ADR-055 §9
   summary, and `pipeline-state.json`. It writes only
   `<state_dir>/status-comment.json` (the comment id, tmp+mv) and
   `<state_dir>/status-comment.log`. It has no path to the event bus; no new
   event type exists for it.

3. **One comment per run.** `POST` once, `PATCH` forever after. The first
   body line is `<!-- zbuild-run-status run_id=<id> -->`; when the id file is
   gone (resume, a restarted sidecar) the comment is rediscovered by that
   marker before anything is created. A `PATCH` 404 (someone deleted it)
   allows one re-create per process, then gives up — a vandalised comment
   cannot fan out.

4. **Row model.** One row per stage dispatch, **newest first**, keyed by the
   envelope `seq` (`6.1.3` = runner cardinal · cycle iteration · member
   position). `plugin.run.start` opens a row (first per seq; nested hook
   calls re-emit and are ignored); `cycle.member.dispatch.complete`,
   `stage.complete`, `stage.fail` and `plugin.run.error` close it — by seq when
   they carry one, else the latest open row for that stage name (`stage.fail`
   and the cycle-unit `stage.complete` fire after the label is unset).
   A member not run in a round is its own row saying why: `not run — <what
   it requires> failed` (#2640) or `skipped — nothing waits on it` (audit D,
   2026-12-14; it replaced the one row per round of members reused on an
   unchanged tree, `cycle.iteration.reused`, gone). A row that
   never closes keeps its start — that is the row a killed stage leaves
   behind.

   ```
   **6.1.4 test** · iter 1 · 12:20:14Z → 13:21:47Z (61m33s) · **fail** — 686/689: review-lens-test, lint, engine-isolation TIMEOUT
   **6.1.3 build** · iter 2 · 13:35:01Z → running · 16 stage summaries (4 RESOLVE)
   ```

   "What is about to happen" = the `prompt.summaries.injected` counts. A
   running row names no inputs (amended 2026-10-23): every stage gets every
   earlier stage's latest output (ADR-055), so the list was the same long
   string on every row. "What just happened" = the first line
   of the stage's own summary, whole, with the rest of the summary folded
   under it (amended 2026-10-28; it was cut at 200 chars). Prompt bodies stay
   in `stage-io/`.

5. **`seq` on the envelope.** `eb_emit_event` stamps `seq` from
   `ZBUILD_STAGE_IO_SEQ_LABEL` by the same present-only-while-active rule as
   `stage`, validated as digits-and-dots. The label was display-only and the
   runner cardinal was persisted nowhere; without it a consumer had no key to
   pair a stage's start with its end. The stage-less envelope keeps its 8 keys.

6. **Bounded, redacted, advisory.** Each comment is capped at 60,000 bytes
   (GitHub rejects 65,536). A run that outgrows one comment continues in the
   next (amended 2026-10-28; it used to drop its oldest rows behind
   `… N earlier rows omitted — see run log`). The whole body
   passes `apply_scope_redaction` when a scope manifest exists; a redactor
   failure posts nothing. Every `gh` call runs under a 30 s watchdog; every
   failure is one line in `status-comment.log` and `rc 0`. PATCHes are
   coalesced (≥ 5 s apart; terminal events flush at once).

7. **Gates.** Nothing is posted when: `ZBUILD_STATUS_COMMENT=0`;
   `NO_GITHUB=true`; no issue number (a `--goal` run); `--dry-run`; `gh`
   missing or `gh auth status` failing; the target repo's `origin` is not
   github.com. The last gate is what keeps a test's temp repo off GitHub;
   `scripts/run-tests.sh` and the parity fixture additionally pin
   `ZBUILD_STATUS_COMMENT=0`, set there rather than inherited because the
   dogfood's nested suite re-enters through a scrubbed shell (ADR-024).

## Permissions

| | CI (`zbuild-daemon.yml` → `zbuild-pipeline.yml`) | Local |
|---|---|---|
| Token | `secrets.GITHUB_TOKEN`, already job-level env in the pipeline job; `gh` reads `GH_TOKEN` then `GITHUB_TOKEN`. Author: `github-actions[bot]`. | The operator's `gh auth login`. A stray `GH_TOKEN` wins over it. Author: the operator. |
| Scope | `permissions: issues: write` — already declared in both workflows. **No workflow change.** | Classic PAT `repo`; fine-grained *Issues: read and write*. |
| Calls | `POST /repos/{o}/{r}/issues/{n}/comments` once, then `PATCH /repos/{o}/{r}/issues/comments/{id}`. PR numbers work too (PR comments are issue comments). Fork PRs get a read-only token → 403 → logged. | Same. |
| Rate budget | 1,000 req/hr per repo for `GITHUB_TOKEN` in Actions (not the 5,000 user-PAT figure). Coalescing keeps a run at ~60–100 requests. | 5,000 req/hr per user. |

## Consequences

- The daemon's post-run completion comment is unchanged; the live comment
  is a second, earlier surface on the same issue.
- `zbuild status-comment --run <id> | --state-dir <dir> [--once]` re-attaches
  by hand. `--attach` now resolves the ADR-059 `issues/<N>/runs/<id>` layout.
- Under `ZBUILD_RUNNER_JOB_CONTROL=1` (opt-in) a signal's KILL backstop may
  still cut the final render; the sidecar is exempt from the TERM walk but a
  CI 6 h kill sends its own signals.
- A TERM delivered while a **cycle member** runs is answered by
  `_cycle_on_signal`, which emits `cycle.aborted` and `return`s from the
  handler — the run then carries on to completion. Observed while building
  this; filed separately. The comment shows exactly that (a `cycle.aborted`
  with rows continuing after it).
- macOS event timestamps have 1 s resolution: durations there are whole
  seconds and an instantaneous stage renders `<1s`.

## Implementation Notes

- `scripts/lib/run-status-render.sh` (pure), `scripts/lib/run-status-comment.sh`
  (gate, GitHub I/O, loop, `main`), `core/pipeline/runner-report.sh`
  (`_runner_status_comment_spawn` / `_reap`), `core/event-bus/event-bus.sh`
  (`seq`), `scripts/zbuild status-comment`.
- Tests: `event-bus-seq-envelope`, `run-status-comment-{render,gh,loop}`,
  `runner-status-comment-hook`, `cli-status-comment`
  (unit); `run-status-comment-runner` (integration — the real runner, a
  GitHub that fails every call leaves the exit status alone). Mutation notes
  in `tests/mutation/run-status-comment.md`.
- Tunables: `ZBUILD_STATUS_COMMENT_{MIN_INTERVAL,POLL,GH_TIMEOUT,MAX_BYTES,HEADER_RESERVE,REAP_TIMEOUT}`.

## Amendment 2026-11-24 (#2533) — heartbeat line as first visible line; heartbeat timer

The claim coordinator's staleness check (#2533) needs a live timestamp in the comment body to tell
whether a run is still active. Two changes:

- **The first visible line of a running body is a heartbeat line**: `still running — <ISO8601> — now:
  <stage>` (or `still running — <ISO8601>` when no stage is active). It appears after the HTML
  comment lines (the run-status marker and the holder comment) and before the `### zbuild run …`
  heading. `rsc_render_header` writes it whenever `status == running`. `rsc_finalize_body` drops it
  (a finished body carries no heartbeat line), and bumps the `NR <= 3` guard to `NR <= 4` to account
  for the extra line before the heading.
- **The sidecar loop flushes on the heartbeat interval.** `rsc_tail_loop` now keeps `last_heartbeat`
  and forces `rsc_flush` every `ZBUILD_CLAIM_HEARTBEAT_S` seconds even when `dirty == 0`, while
  `seen_start == 1` and `terminal_seen == 0`. This is the named exception to the §3 rule that an
  unchanged body is never sent: a running body has a fresh ISO8601 timestamp on every heartbeat, so
  the rendered body IS different from the last sent body and the PATCH goes through.

## Amendment 2026-09-19 (#2145) — time first, Eastern, the ceiling

Run 35412141973 was cancelled at GitHub's 360-minute ceiling and the comment said only "running". Three changes:

- **Every row leads with WHEN**: `**9:39 PM ET → 10:38 PM ET (58m16s)** · **6.1.4 test** · iter 1 · **fail** — …`. The seq and stage stay bold and second; a running row reads `**9:39 PM ET → running**`.
- **The reader's zone, Eastern by default.** Events and logs stay UTC; the comment renders `ZBUILD_STATUS_TZ` (default `America/New_York`, labelled `ET` in either season). Any zoneinfo name works; the label is the zone's abbreviation for zones without a fixed label.
- **The ceiling is in the header**: `started 9:16 PM ET · ceiling 3:16 AM ET (1h 20m left)` (`ZBUILD_STATUS_CEILING_MIN`, default 360), and after it `(past ceiling)`. The daemon's post-run step finalizes the comment — `rsc_finalize_issue` finds the newest marker comment on the issue *(amended 2026-11-29, #2663: the one naming this run as holder, else the newest naming none, by a trusted author — never another run's)*, rewrites **running** *(or **delivering**)* to the result, drops the holder line, drops `current:`, and on `cancelled` appends `**cancelled at the 360-minute ceiling** — state persisted — re-add `zbuild-run` to resume`.

## Amendment 2026-09-19 (#2154) — a closed row is a record

A stage writes one summary file and a later iteration overwrites it; re-reading it on
every render made iteration-1 rows change after the fact (#1840 run 5: the
spec-correspondence and build rows for iteration 1 came to show iteration 2's numbers).
The first render after a row closes freezes its summary line into
`<state_dir>/status-comment-rows.json` (`{run_id, rows: {seq: line}}`); every later render —
the sidecar loop, the post-run finalize, a fresh process — serves the snapshot. Only a
non-empty line is frozen, so a row whose summary lands later still reads live until it has
one. Keyed by run id: a resumed run has its own comment and its own record. The file
persists with the state. The design row's "N acceptance SPEC(s)" now counts SPEC
declarations only, not the TESTFILES bindings that start the same way.

## Amendment 2026-10-10 (#1806) — the sidecar does not wake itself

§2 said the sidecar has no path to the event bus. It had one: `rsc_main` sources
`core/pipeline/input-resolve.sh` for the summary path, which sources `verdict.sh`, which sources
the event bus. Every render passes the body through `apply_scope_redaction`, which reports
`redaction.applied` — into the `events.jsonl` the loop watches, so each render scheduled the
next one, bounded only by `ZBUILD_STATUS_COMMENT_MIN_INTERVAL`. The #1802 run had about 1,500
such events (stage-less, the largest share of the run's event volume) and 1,476 PATCHes.

- **Nothing in the sidecar process emits.** `rsc_main` replaces `emit_event` and `eb_emit_event`
  with no-ops (`_rsc_no_events`) after its sources are loaded. Redaction still runs on every
  outbound body; only its event is not written. Not at source time: the runner sources this file.
- **An unchanged body is not sent.** `rsc_upsert` keeps the body it last sent successfully and
  returns without a request when the new render is identical. A failed send is not remembered,
  so the next render tries again.
- The "1 s resolution on macOS" consequence above no longer holds: event timestamps carry real
  milliseconds on every host (ADR-065 §5, amended #1806).

## Amendment 2026-10-28 — nothing a stage reported is lost from the issue

On #1944 (2026-10-28) every row was cut at 200 characters mid-word ("…would not be caug…"),
the rest of each stage's summary never appeared, and test-author's row read the same in every
round, so a round that added no test could not be told from one that did.

- **A row shows the stage's whole first summary line**, and the rest of its summary folded under
  it (`<details>`). The snapshot (#2154) freezes both: its values are stored escaped (`esc: 1`),
  so a multi-line summary survives the file; a file without `esc` holds raw single lines.
- **A run that outgrows one comment continues in the next.** Rows fill the parts oldest first,
  each part keeping `ZBUILD_STATUS_COMMENT_HEADER_RESERVE` (20,000) bytes for the header, so a
  full part never changes again and a new row only lands in the newest. The newest part carries
  the run's header (status, open items, current stage); an earlier part says it holds earlier
  stages. Part 1 keeps the run's marker; part k is marked `run_id=<id> part=<k>`, its id kept in
  `status-comment-<k>.json` (part 1's where it always was), and each is POSTed once and PATCHed
  only when its text changes. The finalizer already edits the newest marked comment: the newest
  part. A single row larger than a part keeps its first line and points at the run log for the rest.
- **A stage that writes files says how many** (§4 "what just happened"): build's reason counts
  the files it changed, and test-author's pass or fail reason the test files this attempt changed
  ("changed 0 test file(s)" when it rewrote nothing). A retryable outcome's reason carries no
  count: the engine retries a stage only while an attempt changes its outputs (#2186), and a
  count would make an attempt that wrote nothing look like one that did.

## Amendment 2026-10-29 — a map member has its own row

Each member of a map group has its own row, `<cardinal>.<n> <group>.<element>`, closed with its
own outcome and its own summary, and is not shown as a loop iteration. The group has a row too,
whose summary says whether every member finished (ADR-047 amendment 2026-10-29). On #1801 and
#1944 no lens had a row: a member's events carried no seq.

## Amendment 2026-10-31 — the run stops before GitHub does

#1754's run (41138244027) was killed at GitHub's 360-minute job limit. A killed job keeps no log and runs
none of its later steps, so its files and events were lost and the comment could not say how it ended.
zbuild now stops itself well before GitHub does: the Run pipeline step runs it under
`timeout --signal=TERM --kill-after=15m 315m`, so at 315 minutes it takes its interrupted path — the one a
cancel takes — and saves its state, events and status comment, with up to 15 more minutes before it can
be killed. The step's own limit (`timeout-minutes: 340`) is only a backstop, and the steps after it —
push the work branch, upload the artifacts, finish the comment — then have 20 minutes, on `always()`. The
comment's ceiling is when zbuild stops (`ZBUILD_STATUS_CEILING_MIN: "315"` on the job).

## Amendment 2026-10-31 (#2439) — one row per try

On #1754 (run 41208786459) build was run 4 times in 3 hours and the comment showed one row the whole time:
`build · iter 1 · running`. A retry used to emit only an event the comment ignored, so the row was never
closed and reopened; an earlier rule also folded a retry into the same row, showing only the latest try.
Now the engine announces every retry (`stage.retry`, ADR-054 §6a) and the comment closes the try's row
on the outcome it ended on (`timed_out`, `unusable`, …). The next try opens its own row, and each row of a
retried stage says which try it is, of how many (`try 2 of 3`). What closes the stage closes its latest
try's row.

## Amendment 2026-11-01 (#2443) — the run stops at 345 minutes

On #1754 (run 41249802310) zbuild stopped 11 seconds after it was sent TERM at 315 minutes, and the steps
after it took 5 seconds: the 45 minutes held back for them were never used, and the run ended in the test
stage, short of review. zbuild now stops at 345 minutes (`timeout --signal=TERM --kill-after=5m 345m`),
the step's backstop is 352 minutes, and the `always()` steps have the 8 minutes left before GitHub's 360.
The comment's ceiling is 345 (`ZBUILD_STATUS_CEILING_MIN`). Enforced by
`tests/unit/ci-stop-before-github-test.sh` C1–C3.

## Amendment 2026-11-02 (#2460) — a requirement's label is shown as code

GitHub links `#1805` in a comment and shows the issue's title in its place, so `[#1805/SPEC-3]` read as
`[[bug] --resume … #1805/SPEC-3]`. The comment shows each `[#n/SPEC-m]` label as code, which GitHub leaves
as written; one already between backticks is left alone.

## Amendment 2026-11-06 (#2476) — §4: a row tells the reader what failed, or what the stage produced

On #1805 run 42127743259 a failing design try's row read "the design fails 2 check(s)", and folded under it
"The findings are in design's result. This try is kept as the working copy…"; test-author's read "8 finding(s)
about its assertions are open — the next try fixes them"; a passing build's read "changed 2 file(s) over 1
pass(es), 1 iteration(s)". Since #2470 a stage's findings live in its result only, and the row was built from
its summary only, so nothing said what failed. A row is written for the person reading the issue, not for the
next stage, and says nothing about the stage's mechanics.

- **A try that did not pass says what failed.** *(Audit C4, 2026-12-13: a result's findings read "found:", a stage's open records "open:"; never "what failed".)* When its result holds findings, the row's line is "what
  failed: <the first finding>" with "(and N more)", and every finding is folded under it; nothing of the
  summary is shown (`rsc_row_findings_v`). The result is the stage's primary output; a map member's (a lens)
  is named on its `map.member.dispatch.complete` event (`result_path`). A finding is its text, or a
  lens's severity, message and file. With no findings the row shows the summary, as before.
- **A stage's summary line says what it produced, or what failed.** intake names the requirements it listed,
  each with its words under it; design names its SPECs, each with what it covers; test-author names the SPECs
  it wrote tests for; build names the files it changed (a try cut off at its time limit says so); test says
  how many passed, or which files failed; a review lens and the security lens name what they found, or that
  they found nothing. The counts a reader cannot act on go, and so does each stage's line about its own rules.

## Amendment 2026-11-06 (#2480) — §4: a row shows what a stage said as text, and where it sits

On #1805 run 42229975998 design's SPECs said `--from-stage <s>`: GitHub took `<s>` for the strike-through tag, nothing closed it, and the rest of the comment was struck through; `runs/<run_id>/` and `<state_dir>` in the lenses' findings vanished as unknown tags. Design in delivery round 2 read "iter 1" (build_test_cycle's round; the outer one only in the position number). A failed row said its first finding twice: as its line, and first in the list folded under it. test-author's failed row read "ENTR-1: 1 part to fix" and `unusable`; a lens still running read `review_lenses`.

- **A stage's words are text.** `<` and `>` a stage wrote are escaped outside code spans — in a row's line and what is folded under it (`_rsc_text_v`), in its findings, and in the open items (`_RSC_JQ_ESC`); inside a code span they stay. The renderer's own `<details>` stay tags.
- **A row names the round of every loop it is inside**, by the loop's name when its `cycle.start` named it: `delivery_loop round 2 · build_test_cycle round 1` (`rsc_rows_json` keeps each position's loop; `rounds`). A map member is in its group's rounds.
- **A failed row says each finding once.** One finding: its first line is the row's line, the rest folded. Several: the line says how many, by severity when they carry one (`3 findings: 1 high, 2 medium`), and each is folded once. This replaces "the first finding (and N more)" of the 2026-11-06 #2476 amendment.
- **A try run again because its result held findings shows as failed.** `unusable` with findings is a stage's own check finding something (test-author, #2460); the row says `fail`. `unusable` with none — a reply that could not be read — stays. *(Audit C4, 2026-12-13: it shows the records' word — failed or finished — never `fail`; see that amendment.)*
- **test-author's finding says what is wrong first:** `ENTR-1 Given: <the judge's reason>` — each part and why — then the SPEC whole with its lines marked; not "ENTR-1: 1 part to fix" (`_sc_judge`).
- **A running map member shows its own name** (`review_lenses.correctness`), from the unit its start names.

## Amendment 2026-11-06 (#2482) — §4: every row is its own paragraph

On #1805 run 42293991602, design's first try failed with one finding. Since #2480 such a row has no fold, and intake's row began on the very next line, so GitHub joined the two into one line. A running row has no fold either, and ran into the row below it the same way.

- **A blank line ends every row**, whatever the row holds (`rsc_render_pages`, `scripts/lib/run-status-pages.sh`). Markdown joins two adjacent lines into one paragraph; a row ending in `</details>` only looked separate because the closing tag ends the block.
- A part's size counts that blank line, so where a part ends is unchanged in kind.
- **A failed row with several findings names what they are about.** *(Audit C4, 2026-12-13: "found:" in place of "what failed:".)* The same run's test and issue-acceptance rows read only "what failed: 2 findings". When none carries a severity and each names a requirement or SPEC on its first line, the line names them, once each, as code: "what failed: `LOOP-1`, `GUAR-2`". Lens findings, which carry a severity, are still counted by it; findings that name no id are counted.

## Amendment 2026-11-09 (#2508) — §4: the questions design could not settle are shown

On #1805 run 42556446368 nobody settled whether `--from-stage` needs `--resume`: the issue did not say, design never said it had to decide, and issue-acceptance read it one way in one run and the other way in the next. Design now writes `UNCLEAR: <id> | <the question> | <what it assumed>` for a requirement it does not understand, and carries on with that assumption (ADR-069, amended 2026-11-09).

- **The comment shows each question from the moment design writes it**, under the header, whatever the run's state: "Questions design could not settle (it went on with the assumption shown)", then one line each, `- <id>: <question> — assumed: <assumption>`. The person who can answer is reading the issue; a question kept until the run ends comes too late to change it.
- They are read from the design the design stage writes, `artifacts/design.md`, by one reader (`scripts/lib/unclear.sh`), shared with the end-of-run report (ADR-068 §8, amended 2026-11-09) and the PR description (ADR-040, amended 2026-11-09). A line inside a fenced block, or one missing a part, is not a question.
- What design wrote is text: `\`, `[`, `]`, `<` and `>` are escaped, as the PR body escapes plan text.

## Amendment 2026-11-21 (#2579) — §4: an open finding is named by its id

The run summary named an open finding by its check and its place in the list ("lens-red-team-code finding 1"); the prompts and the answers name it by its id (ADR-068 §5, amended 2026-11-20), so the summary and the run's own words did not match.

- **§4: every report of what is still open names a finding by its id** — its record's id (amended 2026-12-15, D-3: findings are records, ADR-077; the `finding-ids-<code>.json` files are gone) — and by its check and place only when it has none.

## Amendment 2026-11-21 (#2582) — §4: the stop line names the stage that stopped the run, and its reason

On #1764 run 44910536811 the run's comment said "stopped: the model could not be reached"; the merge code inside `pr` had stopped it, and no model was called (ADR-054 §6, amended 2026-11-21).

- **§4: when a stage stopped the run, the status comment, the completion comment and the end-of-run words say so: "stopped: <stage> stopped the run — <the stage's reason>"** (`run_end_words`, `scripts/lib/run-open-items.sh`, from the engine's `stage_stopped:<stage>:<reason>`). "The model could not be reached" is said only when a model call failed.

## Amendment 2026-11-22 (#2586) — §4: the end of every run says why it stopped, naming the blocker; the open items include every stage's failed checks

On #2532 run 45017980554 (`out_of_tries:build_test_cycle`) the status comment's header showed no stop line, the completion comment said only "build_test_cycle found no way forward in its tries", and the open items missed build's unfinished step and the failing test: they were read only from `*-result.json` files.

- **§4: the header of a run that ended always says why** — the end's own reason (`pipeline.end`) when nothing aborted the run, in words (`run_end_words`) — **and names each blocker by its id and the check that opened it:** "… — blocked by BUFND-35 (build), TEFND-1 (test)". A running run's header names none.
- **§4 (ADR-068 §8): the open items are read from every stage's result,** whatever its name: any result (one with a `result_contract`) whose outcome did not pass — build's `build-summary.json`, the test stage's `test-results.json` — and a stage that hands its findings on in `<name>-*-result.json` files is read through those only. The check is named by its file, its `-result`, `-results`, `-summary` or `-verdict` ending taken off.

## Amendment 2026-11-23 (#2598) — a group's summary row follows its members

Rows are kept in the order they started, and the comment shows the newest first. A group's row, such as review_lenses, starts a moment before its members, so it sorted as the oldest: read in time order, "all 6 lenses finished" came before the lenses. A group's row now follows its last member, so its summary is shown above the work it summarises. Every other row keeps its place, and the members' own order is unchanged.

## Amendment 2026-11-24 (#2607) — §4: the stop line never drops the engine's reason; the end-of-run steps take no stage's row

- **A reason the stop line has no words for is shown as the engine wrote it:** "stopped: <reason>".
  - It goes on one line (newlines, carriage returns and tabs become spaces), with credentials masked, capped at 300 characters like a stage's stop (#2582).
  - `run_end_words` gives it to the status comment's header, the completion comment and the end-of-run words alike. The completion comment reads the run's last `pipeline.end` reason whole (`run_end_reason`).
  - "stopped before finishing" is said only when the engine gave no reason, or a blank one.
- **Every code the engine writes has words and is never shown raw.** Added:
  - `config_invalid`: the run's template is not valid.
  - `error`: a loop could not keep its own state.
  - `contract_violation:<what>`: a stage's result could not be used, and why (e.g. "it left no result").
- **The end-of-run words follow the stop.** When a leaf stage's result breaks the stage contract, or the stage reports a failure, the words say that stop. *(Audit C2, 2026-12-12: a stage that broke — "stopped: a stage's output could not be used (<word>)" — or one something open still waits on — "stopped: <stage> left work open that still waits on it"; `tests/unit/run-open-items-test.sh` O3, C2. Audit C3: what waits on a stage whose manifest says `stops_run` — "stopped: the issue's words must change (no stage can change them)", naming no stage; C3.)* Before, they read the loop's last reason and could say "The run finished".
- **The end-of-run steps (`always_run:` — release, persist) carry no step number.** They are no stage of the run, so the status comment takes none of them for a stage. The last stage's row keeps its end and how it ended.

On #2533 run 45403848593 the engine stopped the run because the test stage changed files it may not change (`broken: test changed files in the repository that it may not change: …`). That reason had no words, so both comments said only "stopped before finishing", above 13 open items left over from earlier rounds. Release and persist then ran with the test stage's number (3.1.1.2.4), and the test stage's row read "→ running" on a finished run.

## Amendment 2026-11-25 (#2611) — §4: a lens summary says each finding once; the stop line says a member's own reason

- **A lens summary says each finding once** (`stage_lens_findings_head_v`, `scripts/lib/stage-summary.sh`). One finding is the summary's line, with no list under it. Several are counted on the line by severity — "found 2 findings: 1 high, 1 medium", as the status row says — and the list under it names each. On #2533 run 45644128060 each summary said its first finding twice.
- **A loop that still has rounds never says it ran out of tries.** A member that stopped the run with its own reason is named with it (`stage_stopped:`, ADR-068 §3, amended 2026-11-25).

## Amendment 2026-11-26 (#2627) — §4: a row shows every finding its try wrote

- **§4: a stage's row reads each of its results, not only its main one.** A try that did not pass shows the findings of its primary output and of each other JSON output its manifest declares that this run of the stage wrote (`stage_result_is_current`, ADR-068 §8) and that did not pass, as `open_items_json` reads a check's result (`rsc_row_findings_v`, `scripts/lib/run-status-text.sh`). A finding's routed copies (outputs by topic) carry no outcome and are not read, so each finding is listed once. A result that does not parse is left out and the rest are read. On #1722 run 45872552515 the test row said "9 findings": the acceptance check's finding, in `acceptance-gate-result.json`, was the tenth.

## Amendment 2026-11-27 (#2640) — §4: a member held back, and a try not run again, say so

§4 keeps one row per stage dispatch. Two things the engine decides without a dispatch now have their row text:

- **A loop member a requirement held back** (`requires:`, ADR-068 §3, amended): `cycle.member.not_run` gives it a row of its own, `**<when>** · **<seq> <member>** · not run — <what it requires> failed` *(audit C2, 2026-12-12: "failed" by ADR-077's one rule — it broke, or something open waits on it; it said "did not pass")*.
- **A try the engine did not run again because it changed nothing** (`stage.retry.refused`, ADR-063, amended): the try's row ends `· not run again: the try changed nothing`.

## Amendment 2026-11-28 (#2534) — §4: a run refused for a claim says it did not start

A run whose claim is refused (`pipeline.refused.claimed`: another run holds the issue, or claimed it first at the same moment, ADR-005 §5) ends before `pipeline.start`, so it has no status comment and no `pipeline.end`. Its end reason is `claimed` (`run_end_reason`), and its words are "did not start: another run is working on this issue" (`run_end_words`), which the completion comment opens with. A refusal because the claim could not tell whether another run was first (its event carries `why`) is `claim_unsure`: "did not start: it could not tell whether another run had claimed this issue first". Only these refusals are; a run refused by the run cap is not.

## Amendment 2026-11-29 (#2663) — §4: delivering, and post-run finishes only this run's comment

- **A CI run that hands its PR off is shown as **delivering**, not finished.** From the run's end on — known from the hand-off itself (`zb_ci_handed_v`), and recorded in the exit path as `pipeline.claim.held_for_delivery` — the header says **delivering** and keeps the holder line, because the claim is still held while the deliver job runs (ADR-005, ADR-057).
- **post-run finishes this run's comment, never another run's.** `rsc_finalize_issue` is given the run's URL. Among comments by a trusted author (the CI bot, an owner, a member, a collaborator) it takes the newest that names this run as holder; only when none does, the newest that names no holder (a run with no claim). A comment naming another holder, or a stranger's, is never finished. The finish turns **running** or **delivering** into the result and drops the holder line.

## Amendment 2026-12-02 (#2676) — §4: a record drawn into the comment is escaped by the record renderer

As stages move to the shared record (#2677–#2681), what the comment shows of a record — its id, state, text and fields — is drawn by `zb_rec_render_people … markdown` (ADR-077 §9), not by this renderer's own escaping: a record's text is stored as written, so no part of it is a code span kept as it is; HTML and every markdown mark are escaped, and nothing GitHub would link is left whole. An id is shown only once saved output holds it — a saved copy of a stage's records file, or another saved file holding it as an object's id, never one only named in a text (#2677: each stage keeps its own file; ADR-077 §9), and a stage's refused write, or a records file that cannot be used, is said on its status line (`zb_rec_status_line`). What a stage still writes outside the record keeps §4's rules (`_rsc_text_v`, `_RSC_JQ_ESC`) until that stage moves. Enforced by: `tests/unit/record-render-test.sh` D3, D5, D7, D12, D14–D16; `tests/unit/record-render-secrets-test.sh` D56, D59.

## Amendment 2026-12-04 (#2677) — a records write that fails is said in the status line's words

When the test stage's records cannot be written, the run fails and its reason, which the status row shows, says why in `zb_rec_status_line`'s words. A stage that keeps records (the test stage) has them drawn for people by `zb_rec_render_people` from the saved copy the run keeps each time it saves its state (`<state>/saved`, `_artifact_persist_keep_saved`; decided with the user 2026-12-04), so an id is shown only once saved: its row lists its open records (each with its fields; *audit C4, 2026-12-13: as "open:", never "what failed"*), and each open record is an open item, in the comment and in the log the run prints when it stops (`rsc_records_v`, `rsc_records_items_v`, `scripts/lib/run-status-records.sh`), by its id once saved and as a new finding before; its result adds no item of its own beside them, and §4's header names its blockers by those ids. A closed record is in neither.

## Amendment 2026-12-13 (audit C4) — §4: a row says what the records say

Decided with the user 2026-12-13 (audit F33, F18; ADR-077's one rule for failed, audit C2). A row never shows a stage's own pass or fail:

- **A finished try's word is the records'.** A try that exited non-zero with a pass or fail word reads **failed** with its exit code; one the engine failed (`stage.fail`) reads **failed**; a try the engine runs again keeps its exit code, and one run again because a finding waits on it (`complete`) reads **failed** — waiting on it. The word is worked out when the row is first drawn after the try closes. A try that judged pass or fail, or ran again for what it found, reads **failed** — waiting on it: <ids> when something open waits on its stage (or on a stage in it, a loop), **failed** with the reason when the records cannot be read, else **finished**. An id no saved copy holds yet is counted ("1 new record"), not named, and the row is drawn again until it is. A try that broke keeps its own word and exit code (`error rc=1`, `timed_out rc=124`). The word is frozen with the row's text (`rsc_row_word_v`, `scripts/lib/run-status-text.sh`).
- **What a stage raised and is still open is "open:", never "what failed".** One record is named with what it waits on, several are counted ("open: 3 records"), folded under "open records".
- **Counts are of records.** A running row reads "previous work from <n> stage(s) · <open> of <all> records open", and a loop's banner "summaries(<n> stage summaries, <open> of <all> records open)" (`zb_run_records_count_v`, `core/pipeline/loop-waits.sh`; the sidecar sets the records rule up once, `rsc_records_warm`, so a refresh does not build it again — ADR-065); neither counts failing stages, and `stage.previous_work.written` no longer carries a failing count.
- **A records file restored from an earlier run is shown** like the run's own: the engine's done rule reads it too, so its open records are rows' and open items' as well.

## Amendment 2026-12-14 (audit D-2) — §4: a row's findings are its records

A try that did not pass shows what it raised and is still open: its stage's records (#2677 R6). No result holds a findings list any more (ADR-068, amended 2026-12-14), so a row reads none from a result; with no records it gives the summary.



## Amendment 2026-12-17 (#2754) — the open items read every stage's one output file

§4's open items are read from every stage's one output file (ADR-054 §5, amended 2026-12-17): `<stage>-output.json`, the check named by its name with `-output` taken off. The other result names (`-result`, `-results`, `-summary`, `-verdict`) and the `result_contract` test are gone. A report a stage keeps of its own check (the test stage's `acceptance-gate-result.json`, read only by the test stage) is no stage's result: what it found reaches the open items as that stage's records.

## Enforced by
- Amendment 2026-12-17 (#2754: open items from the one output file) → `tests/unit/run-open-items-test.sh` O1 (a failing check's findings and its reason, read from `<stage>-output.json`); `tests/integration/test-checks-own-run-test.sh` R4 (the acceptance check's finding is one of test's records)
- Row words amended 2026-12-12 (audit C2: a member held back says what it requires "failed") → `tests/integration/cycle-member-requires-test.sh` [#2640/SPEC-1] ("...and why it did not run")

- Amendment 2026-12-14 (audit D-2: a row's findings are its records only) → `tests/unit/status-row-findings-test.sh` W17, W13, W7
- §4 amendment 2026-11-29 (#2663: delivering; post-run finishes only this run's comment) → `tests/unit/claim-held-for-delivery-test.sh` HD5 (delivering, with the holder, from the run's end), HD8 (this run's comment under newer ones; never another run's, a no-holder one when this run's is there, or a stranger's; a run with no claim still finished)

- §4 amendment 2026-11-28 (#2534: a refused claim's end words) → `tests/integration/claim-refusal-test.sh` [#2534/SPEC-1] (from the real runner's events, into `run_completion_body`), [#2534/SPEC-4] (`claim_unsure`, F3); `tests/unit/run-open-items-test.sh` [#2534/SPEC-1] (the run cap's refusal is not one)

- §4 amendment 2026-11-27 (#2640: a member held back, a try not run again) → `tests/integration/cycle-member-requires-test.sh` [#2640/SPEC-1] (the not-run row, from the engine's own events); `tests/unit/run-status-retry-row-test.sh` [#2640/SPEC-2] (the try's row)


- §4 amendment 2026-11-26 (#2627: every finding a try wrote) → `tests/unit/status-row-findings-test.sh` W9 (the acceptance check's; the suite's are test's records until R6, #2677) (W10–W12 gone with audit D-2: no result is read for findings — W17)

- §4 amendment 2026-11-25 (#2611: each finding once; a member's own reason) → `tests/unit/stage-summary-says-what-test.sh` S6, S7; `tests/integration/cycle-map-member-test.sh` M5, M6

- 2026-11-24 amendment (#2533: heartbeat line; heartbeat timer):
  - heartbeat line as first visible line (stage present) → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-1
  - heartbeat timer fires PATCH when dirty==0 → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-1, DSHBT-2
  - exactly one heartbeat line per body → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-1
  - heartbeat line without stage when no stage active → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-1 (no-stage)
  - rsc_holder_line_v unaffected by heartbeat line before `###` → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-13
  - a finished body keeps no heartbeat line and says its end (`NR <= 4`) → `tests/unit/run-status-comment-heartbeat-test.sh` DSHBT-18

- 2026-11-23 amendment (#2598: a group's summary row follows its members) → `tests/unit/status-group-row-order-test.sh` G1, G2

- §4 amendment 2026-11-22 (#2586: why it stopped, the blocker, every stage's failed checks) → `tests/unit/run-stop-names-blocker-test.sh` B1, B2 (build's and the test stage's results are open items, by id), (B3 gone with audit D-2: no routed results), B4 (a passing one is none), B5 (the header says why and names each blocker), B6 (a running run's names none)

- §4 amendment 2026-11-24 (#2607: a reason with no words is shown as written; the end-of-run steps take no stage's row) → `tests/unit/run-open-items-test.sh` R3 (as written, one line, capped; no reason at all), R4 (every code the engine writes in words, never shown; carriage returns and tabs; a blank reason; a credential masked; the run's last end reason read whole into the completion comment); `tests/integration/stage-stop-names-cause-test.sh` S7 (a stage that left no result: the end-of-run words say so, never "finished"); `tests/integration/always-run-exit-paths-test.sh` SPEC-7 (release carries no step number; the stage's row ends before release starts)

- §4 amendment 2026-11-21 (#2582: the stop line names the stage and its reason) → `tests/unit/run-open-items-test.sh` R2 (the words, and the completion comment); `tests/integration/stage-stop-names-cause-test.sh` S1, S2 (the stop line and end-of-run words of a real run, and the state's reason the comment reads)

- §4 amendment 2026-11-21 (#2579: an open finding is named by its id) → `tests/unit/result-outcome-test.sh` O10
- §4 amendment 2026-11-09 (#2508: the questions design could not settle are shown) → `tests/unit/unclear-questions-shown-test.sh` (was Q1 — #2681: no reply or file is read for UNCLEAR lines; a question is a record — `tests/unit/old-forms-gone-test.sh` OG6) (the reader), Q2 (the comment, while running), Q5 (no question, no section)

- §4 amendment 2026-11-06 (#2480: a stage's words are text; every loop's round; each finding once; fail, not unusable — the records' word since audit C4; a running member's name) → `tests/unit/status-row-text-test.sh` X1–X3, R1, R2, L1; `tests/unit/status-row-findings-test.sh` W7 (W1, W5, W6 gone with audit D-2: findings are records, W13); `tests/unit/design-check-every-part-test.sh` (design's validator judges each part), `tests/unit/test-author-correspondence-test.sh` SPEC-3, `plugins/agent/test-author/tests/test-author-reply-form-test.sh` TR3, TR6 (test-author's check), `tests/unit/test-author-already-done-test.sh` U1 (an untestable SPEC ends the round) — #2678: in the record form; gwt-judges-test.sh retired; `tests/unit/test-author-correspondence-test.sh` SPEC-3; `tests/unit/judge-feedback-test.sh` F5; `tests/unit/run-status-comment-render-test.sh` SPEC-3, SPEC-9

- §4 amendment 2026-11-06 (#2476: a row says what failed, or what the stage produced) → `tests/unit/status-row-findings-test.sh` W3, W4 (W1, W2 gone with audit D-2: W13); `tests/unit/stage-summary-says-what-test.sh` S1–S7; `tests/unit/build-round-summary-test.sh` R1, R2
- Amendment 2026-11-02 (#2460: labels shown as code) → `tests/unit/run-status-comment-render-test.sh` #2460
- Amendment 2026-11-01 (#2443: stop at 345 minutes) → `tests/unit/ci-stop-before-github-test.sh` C1–C3
- Amendment 2026-10-28 → `tests/unit/run-status-comment-pages-test.sh` P1–P2 (the whole line, the rest folded), P3 (the snapshot keeps it whole), P4–P6 (parts, not omissions; the newest has the header; earlier parts do not change), P7 (one comment per part); `tests/unit/run-status-comment-render-test.sh` SPEC-4 (never cut), SPEC-6 (no omission); `tests/unit/test-author-loop-test.sh` A9 (test-author counts the test files it changed); `tests/unit/test-author-test.sh` SPEC-14 (a retryable outcome carries no count)

- Open items list only results this run wrote (#2378) → `tests/unit/run-open-items-test.sh` O10

- §1 → `tests/unit/runner-status-comment-hook-test.sh`; `tests/integration/run-status-comment-runner-test.sh` (a GitHub that fails every call leaves the exit status alone)
- §2 → `tests/unit/run-status-comment-render-test.sh` SPEC-8 (no emit call, no event-bus source); `tests/unit/run-status-comment-quiet-test.sh` Q1 (a render with the real redactor adds nothing to `events.jsonl`), Q3 (a live sidecar with nothing new sends no PATCH and its events file does not grow)
- §3 → `tests/unit/run-status-comment-gh-test.sh` (POST once, PATCH after, the id persisted and rediscovered); `tests/unit/run-status-comment-quiet-test.sh` Q2 (an unchanged body is not sent)
- §4 → `tests/unit/run-status-comment-render-test.sh`; `tests/unit/run-status-comment-loop-test.sh`
- §4 amendment 2026-10-23 (a running row names no inputs) → `tests/unit/run-status-comment-render-test.sh` SPEC-3, SPEC-5
- §5 → `tests/unit/event-bus-seq-envelope-test.sh`
- §6 → `tests/unit/run-status-comment-render-test.sh` SPEC-6 (the bound), SPEC-7 (redaction); `tests/unit/run-status-comment-gh-test.sh` (every failure is advisory)
- §7 → `tests/unit/run-status-comment-gh-test.sh`; `tests/unit/cli-status-comment-test.sh`
- Amendment #2145 → `tests/unit/run-status-comment-render-test.sh`
- Amendment #2154 → `tests/unit/run-status-comment-render-test.sh` SPEC-9
- Amendment 2026-10-31 (the run stops before GitHub does) → `tests/unit/ci-stop-before-github-test.sh` C1–C4
- Amendment 2026-10-31 (#2439: one row per try) → `tests/unit/run-status-retry-row-test.sh` T4–T7
- Amendment 2026-10-29 (a map member has its own row) → `tests/integration/map-members-reported-test.sh` MR1–MR4, MR6
- Amendment 2026-11-06 (#2482: every row is its own paragraph) → `tests/unit/run-status-comment-pages-test.sh` P8; `tests/unit/status-row-findings-test.sh` W13 (a failed row names its open records; W1, W8 gone with audit D-2)
- Amendment 2026-12-02 (#2676) §4 (a record drawn into the comment is escaped by the record renderer) → `tests/unit/record-render-test.sh` D3, D5, D7, D12, D14–D16
- Amendment 2026-12-04 (#2677: a records write that fails; a stage's records drawn for people from the saved copy, R6) → `plugins/tool/test/tests/records-unit-test.sh` R5; `tests/unit/run-stop-names-blocker-test.sh` B2 (an open record an item, by its id once saved, with why), B5 (the header names it), B7 (no item of the result's beside), B9 (an unsaved one a new finding); `tests/unit/status-row-findings-test.sh` W13 (the row names the open records; a closed one and an unsaved id never), W9; `tests/unit/records-saved-copy-test.sh` S1–S3 (the saved copy)
- Amendment 2026-12-13 (audit C4: a row says what the records say) → `tests/unit/status-row-records-words-test.sh` RW1–RW11, RW13–RW15 (RW12 gone with audit D-2); `tests/unit/loop-waits-test.sh` LW13; `tests/unit/status-row-findings-test.sh` W7, W9 (W1, W2, W5, W6, W8 gone with audit D-2); `tests/unit/run-status-comment-render-test.sh` SPEC-3; `tests/unit/run-status-retry-row-test.sh` T7; `tests/integration/map-members-reported-test.sh` MR2; `tests/unit/run-status-render-time-test.sh` SPEC-1; `tests/integration/always-run-exit-paths-test.sh` SPEC-7
- Amendment 2026-12-14 (audit D: a row `skipped — nothing waits on it`; the reused row gone) → `tests/integration/loop-member-waits-test.sh` W2 (the row names the member and why it did not run); `tests/unit/run-status-comment-render-test.sh` SPEC-3 (skipped rows, no reused row)
