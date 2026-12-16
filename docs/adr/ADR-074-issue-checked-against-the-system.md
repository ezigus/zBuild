# ADR-074 — An issue is checked against the repository as it is before work starts

**Status:** Accepted (2026-11-26); amended 2026-12-15 (audit E, decided with the user: the check is intake's third call, the repository check; the issue-check stage is gone — §1, §4, §5, §6; a goal run's text is judged whole — §3); amended 2026-12-15 (audit E, F21 §3: no suggest type; F14: a finding with a bad quote is left out and its requirement stays owed); amended 2026-12-14 (audit D2/D3, §1: issue-check runs in `delivery_loop`, after intake, when something waits on it); amended 2026-12-06 (#2678 R2: its judgements are records; its call replies in the record reply form); amended 2026-12-12 (audit C3, §3: issue-check ends `fail`, exit 0; the engine stops the run).
**Issue:** #2614 (#1722 run 45739271221)
**Amends:** ADR-070 §1 (intake reads only the issue; this stage reads the system)
**Related:** ADR-054 §6 (`misconfigured` ends the run), ADR-068 §3 (`requires:`), ADR-051 §2 (personas), ADR-072 §3 (the block answer form, quotes checked), ADR-066 (every ADR statement has a test)

## Context

#1722 was written in August against the shape-floor check. #2556 removed that check and its `shape_floor.*` events on Nov 16, and ADR-040 says they stay removed. On #1722 run 45739271221:

- intake restated the requirements as written — it answers from the issue alone, with no tools and one turn (#2448), by design;
- design saw "the shape-floor result" as an unclear word, assumed a reading, and wrote an ADR-040 amendment that "supersedes" #2556;
- no lens used `fix: issue`, the word for an issue that contradicts an ADR.

The run spent 2h11m and $20 re-adding what an ADR had removed, and opened no PR. Nothing in the pipeline compared the issue with the system as it is.

## Decision

1. **A stage of its own, after intake, before the design loop** (`issue-check`, `plugins/agent/issue-check`). Intake stays an issue reader with no tools; judging the issue against the code needs tools, a stronger model and a judgement intake would be making about its own restatement. It is in `simple.yaml` only: `deployed.yaml` runs the last steps of a change already built.
2. **Four judgements, one per requirement**, in the record reply form (ADR-077 §8; amended 2026-12-06): still needed is the status `holds` on intake's record; otherwise a finding of issue-check's own about it, of type `already-true` (the system already does it), `contradicts-adr` (a live ADR decided otherwise and the issue does not say it changes that decision — a requirement that would reverse a recorded decision is this, since only the issue's author may reverse it; an issue that names the ADR and says it amends or supersedes the statement is still needed) or `gone` (it is about code, a check, an event or a file that has been removed or replaced). Every finding quotes `<file> | <a line of at least three words>`, checked against the repository; a `contradicts-adr` quote is an ADR's line, in `docs/adr/`. A requirement with no answer, both answers, two findings, or a quote that is missing, too short or not in its file is asked again once, then the answer is `unusable` — the run never stops on a guess.
   **The system is where the run's branch began.** On a rerun the branch holds this issue's own earlier work; the call is told the commit the branch started from on the default branch (its merge-base), and judges the system as it is there, so its own earlier work is never read as `DONE`.
3. **Any requirement not `NEEDED` ends the run**, `misconfigured` (the operator fixes it — ADR-054 §6), and the stage exits non-zero, so the runner names it with its reason (`stopped: issue-check stopped the run — the issue needs rewriting: …`). The reason names each requirement and its judgement; each is a finding in its records (its text names the requirement, why, and what the issue could ask instead, `ACCEPTED IF`; its quote), and the run's last comment lists them among the open items. The answer ends with a better set of requirements, one finding of type `suggest` each: kept in the result (`data.suggested`) and shown in its report. A problem with no better set is asked again. An issue run whose requirements intake did not write is `broken`; a goal run, with no issue, passes. *(Amended 2026-12-12, audit C3 — ADR-077: issue-check no longer stops the run itself; it ends `fail`, exit 0, and its findings wait on intake, whose manifest says `stops_run`, so the engine stops the run: "stopped: the issue's words must change".)*
4. **It runs in every run where something waits on it** (amended 2026-12-15, D-3: the 2026-12-14 amendment's rule), a rerun included, and keeps no earlier verdict: the code moves between runs even when the issue does not. A `--resume` continues the same run, and skips a stage that completed in it, as for every stage.
5. **One read-only call** (`calls: main: [read-files, read-git, read-github]`), as the architect.
6. **The process cost:** a simple run makes one more dispatch, the per-dispatch cost ADR-065 §6 budgets. The cost of what was there before does not rise: the budgets of the mocked full run (whose own template has no issue-check) are unchanged.

## Implementation Notes

- `plugins/agent/issue-check/plugin.sh`: the prompt (`_ic_prompt`), the reader (`_ic_plain_v`, `_ic_parse`, over `zb_reply_join_v` and `judge_reply_line_v`), quotes checked by `judge_quote_check_v`, findings numbered by `stage_findings_route_each` with the `report` topic (no stage takes them), the starting commit from `zbuild_resolve_merge_base_v`.
- `config/templates/simple.yaml`: `issue-check` after `intake`; `retry: 1` for an unusable answer.
- `core/pipeline/template.sh`: `requires: all` leaves out a `blocking: false` stage (ADR-068 §3, amended).

## Amendment 2026-12-06 (#2678 R2) — its judgements are records

Each stage states what it finds as its own records (ADR-077). Issue-check's manifest sees requirements and creates findings, and it is shown the limits with the requirements (a limit is a requirement record, so it waits on issue-check's status too): a requirement still needed gets its status, `holds`, in `issue-check-records.json`, once for each move of it; one not still needed is a finding about it by its id (type `already-true`, `contradicts-adr` or `gone`; its why and what would settle it in its text; its quote), closed on a later try that judges it still needed, raised as a new finding when it is not again (amended 2026-12-15, ADR-077 D-3: a closed finding is never reopened) (`plugins/agent/issue-check/lib/records.sh`). A records write that fails ends it broken, in the library's words. Its report, its better set of requirements and its stop (§3) stand; intake's manifest says findings about its records stop the run, so the stop is also the engine's rule (ADR-077).

## Amendment 2026-12-06 (#2678, decided with the user: every rebuilt stage in the new shape) — the record reply form

Issue-check's one call is shown intake's requirements drawn by the shared prompt renderer and replies in the one record reply form, through the one take every stage uses (`zb_rec_reply_take`), its rules the take's hook (`_ic_hold`): no `NEEDED:`/`DONE:`/`CONTRADICTS:`/`GONE:`/`SUGGEST:` lines, and no parser of its own. A line in the old form is a form problem, asked again. After the take a mechanical check closes its findings about a requirement it answered `holds` or that intake no longer lists, and any suggest record an earlier run left (`_ic_records_close`; audit E, F21: there is no suggest type). Its report is drawn from its records.

## Amendment 2026-12-14 (audit D2/D3) — §1: issue-check runs in the delivery loop

Decided with the user 2026-12-14. Issue-check stays after intake and before the build loop, but both now run inside `delivery_loop` (`simple.yaml`: `[intake, issue-check, build_test_cycle, review_lenses]`, `stop_run_on_fail: [intake, issue-check, build_test_cycle]`), each only when something waits on it (ADR-077, the audit D amendment): issue-check when a requirement has no status of its since its latest change. `pr` requires `delivery_loop`.

## Amendment 2026-12-15 (audit E) — §3: no suggest; a bad quote is left out
- **§3: no `suggest` type.** What the issue could ask instead is each finding's ACCEPTED IF; the result has no `suggested`, and a suggest record is refused.
- **§3: a finding whose quote is not in the issue is asked again once, then left out with a note** (ADR-072 §3 amendment 2026-12-15); the requirement it was about is judged by no line, so the stage ends unusable naming it.

## Amendment 2026-12-15 (audit E) — the check is intake's repository check

Decided with the user 2026-12-15. Intake already runs a call that writes the requirements and one that checks them; the check against the repository is its third call, and the `issue-check` stage, its stage file, its plugin and its `IC` prefix are gone (no stage read its output). Every judgement of §2 and the amendments above stands, now made by intake:

- **§1: no stage of its own.** Intake's calls run in order: the writing call; the words check (its fix loop, ADR-070 §1); then the **repository check** on the list they settled (`plugins/agent/intake/lib/repo-check.sh`, `_intake_repo_check`). Its findings are intake's records, prefix `RQ`, of type `already-true`, `contradicts-adr` or `gone`, each `fix: issue-text`; its holds say "the repository: …". `delivery_loop` is `[intake, build_test_cycle, review_lenses]`, `stop_run_on_fail: [intake, build_test_cycle]`.
- **§3: the stop is the standard one.** Intake ends `fail` naming each finding; intake's records stop the run (`stops_run`). A finding left out for its quote leaves intake `unusable`, naming the requirement. **A goal run's text is judged whole**: with no issue there is no list, so the call is shown the run's goal record (hydrate's) as its one requirement, and a finding about it fails intake the same way. An issue run whose list was not written is `broken`.
- **§4: asked only about what changed.** The call is shown only the requirements new or changed since its last status; one with a holds since its latest move is not asked again, and one with a finding about it is (an earlier stop is never kept). A finding about a requirement no longer listed is closed with no call.
- **§5: its own tools, persona, tier and limits.** Intake's stage file gives the call `repo: [read-files, read-git]` (no GitHub), `personas: repo: architect`, `tiers: repo: T2` and `limits: repo: {timeout_s: 600, max_turns: 0}` (ADR-017 §12, amended 2026-12-15). Intake's stage limit in `simple.yaml` grows to hold it (`timeout_s: 1980`, `retry: 1`, issue-check's).
- **§6: one dispatch fewer.** A simple run no longer dispatches a stage for it; the budgets go down (ADR-065).

## Enforced by

- Amendment 2026-12-15 (audit E: the repository check is intake's) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC10 (its tools, persona, tier, limits and budget line), IC11 (a goal run's text judged whole), IC24 (asked only about what changed), IC25 (intake runs it after its words check and writes its outcome; no issue-check stage or template entry), IC19 (fix: issue-text; holds said by the repository check); `tests/unit/call-tier-limits-test.sh` CT1–CT4; `tests/integration/intake-stops-run-test.sh` SR1; `tests/unit/template-simple-yaml-test.sh` SPEC-2, SPEC-18
- §3 amendment 2026-12-15 (audit E: no suggest; a bad quote left out) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC1, IC3, IC23 (no suggest), IC6, IC13 (left out; the requirement owed)
- §1 → `tests/unit/template-simple-yaml-test.sh` SPEC-2, SPEC-11 (issue-check after intake, before the loop), and `[#2614] deployed.yaml runs no issue-check`
- §2 → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC1 (the prompt and its forms), IC3 (already-true), IC4 (contradicts-adr, quoting an ADR), IC5 (gone), IC6 (a quote that is not there: asked again, then unusable), IC7 (a requirement with no answer), IC13 (every finding's quote: none, another file, too short, a contradicts-adr not from an ADR; a type it does not declare; about no requirement shown), IC16 (the starting commit), IC17 (an issue that amends the ADR)
- §3 → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC2 (all needed: pass), IC3 (fail, rc 0 — audit C3; was misconfigured, rc 1; the reason; the finding's why, quote and ACCEPTED IF; the report; no stage takes it; data.suggested gone with audit E, F21), (was IC8, no better set: asked again — gone with audit E, F21: no suggest type; IC23), IC11 (a goal run passes; no requirements on an issue run: broken), IC12 (two problems), IC18 (the open items show the problems and their quotes; the better set is gone with audit E, F21); `tests/integration/intake-stops-run-test.sh` SR1 (a stage in issue-check's place that broke — `misconfigured` — stops the run before design, naming it and its reason; since audit C3 issue-check itself ends `fail`, its findings waiting on intake), `tests/integration/loop-ends-by-records-test.sh` LR7 (such a finding still open at the run's end: "stopped: the issue's words must change")
- §4 → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC9
- §5 → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC10 (the call's tools and persona), IC15 (no file of the repository changes)
- §6 → `tests/e2e/fork-budget-test.sh` (the per-dispatch and full-run budgets, unchanged)
- Amendment 2026-12-06 (#2678 R2: its judgements are records) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC19 (its manifest; holds once a move, again after a move; a finding by id, its type, quote and text; closed when needed again or no longer listed; a new finding then (D-3)), IC20 (limits shown and judged too)
- Amendment 2026-12-06 (the record reply form) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC1 (the record form asked for), IC21 (a line in the old form asked again), IC18 (open items from its records), IC19 (closed by the mechanical check)
- Amendment 2026-12-14 (audit D2/D3, §1: issue-check in delivery_loop) → `tests/unit/template-simple-yaml-test.sh` SPEC-11, SPEC-18; `tests/unit/stage-requires-test.sh` RQ3
