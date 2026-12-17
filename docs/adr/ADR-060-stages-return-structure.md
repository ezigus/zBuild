# ADR-060: Stages return structure; the engine renders prose

**Status:** Accepted (2026-08-28); amended 2026-12-16 (#2681, §1 §7: no JSON envelope is parsed — the envelope code and its lint go; no reply is read for UNCLEAR lines); amended 2026-10-30 (§8); amended 2026-11-28 (#2648: a Decision after a question is a unit of its own)
**Date:** 2026-08-28
**Amends:** ADR-028 (§ output contract — the `--markdown-fields` escaping block and its retired ADR-022 citation)
**Related:** ADR-001 (plugin contract — event namespacing, `provides.events`), ADR-015 (stage-io capture), ADR-018 (envelope parse, LAST-wins), ADR-020/ADR-055 (inter-stage data contract), ADR-054 (stage contract), ADR-021 (cycle semantics — the re-iterate path this reuses)

## Context

Run 32886190954 (issue #1833) aborted 24 minutes in with:

```
✗ _impact_run_inner: impact.json schema violation (requires schema_version=1,
  verdict ∈ {complete,incomplete,error}, missing[], impact_feedback_md string)
```

Every condition that message names was satisfied. The model had written `done\_sentinel` — twice — inside `impact_feedback_md`, backslash-escaping an underscore the way markdown requires. `\_` is not a legal JSON escape, so `jq` refused to parse the object at all, and the gate reported the only failure it knew how to describe.

The run's own stage-io artifact settles what happened. An escape census of the reply: `\"` ×16 valid, `\n` ×10 valid, `\_` ×2 invalid. A round-trip or encoding fault would have corrupted the quotes and newlines too; it did not. The engine's storage wrote `\\_` — correctly escaped — and the wrapper parses cleanly. The malformation was the model's own, and removing exactly those two characters (leaving `schema_version: 1` untouched) makes the gate pass.

Three things made this an architecture problem rather than a typo:

**The prose was redundant.** The reply carried one finding twice — `missing[]` (758 bytes, structured) and `impact_feedback_md` (1545 bytes, the same finding as prose). The larger, redundant half is the half that broke.

**Nothing consumed it.** No plugin declared `impact_feedback_md` as an input. `design_verify_cycle` wires `design-gate.design_gate_feedback → design.design_gate_feedback`; impact is not even a stage in that cycle. The field cost tokens and a run to produce a file nothing read.

**It was not the first time.** #767 (prose preamble), #774 (prompt incompleteness), #783 (postamble), #908 (LAST-wins misselection) are four prior fixes to the same seam, each treating a symptom. The common root is asking a text generator to hand-serialize a markdown document into a JSON string — a task where every backtick, quote, newline, and underscore is a chance to break the envelope.

The stage that never had this problem shows the alternative: `design` tells the model to write `design.md` to a path. It hand-writes no JSON, and it has never hit this class.

## Decision

### 1. Stage → engine: JSON, always

A parsed response envelope carries structured data only. A stage MUST NOT declare a field whose value is a markdown *document*.

### 2. Stage → stage: JSON

Cycle feedback is structured. A downstream LLM consumer reads `missing[]` as well as it reads prose — prose was never required for the machine or the model, only for the human reading a log.

### 3. Engine → human: rendered

Human-readable output is produced by `scripts/lib/artifact-render.sh` from the JSON. `render_impact_md` builds its narrative from `missing[]`; `render_plan_md` and `render_review_report_md` already worked this way. The model authors data; the engine authors presentation.

### 4. Carve-out: a markdown artifact that IS the deliverable

A stage may produce a markdown document when the document is the product — `design.md`. It is written to a **file**, never embedded in an envelope field.

### 5. The line: short plain text is data, documents are not

This distinction is load-bearing and must not be read more broadly than it is written:

| Keep | Ban |
|---|---|
| `reason`, `message`, `summary`, `description`, `evidence` — short plain-text fields inside structured objects | A multi-paragraph markdown *document* as a string field |

`missing[].reason` and `missing[].evidence` are data and stay. `impact_feedback_md` was a document and goes. A field with no home is the pressure that recreates blobs — when a fact does not fit, add a slot for it (this ADR adds `missing[].evidence`), never a free-text dumping ground.

### 6. A malformed reply is re-asked, never repaired

The engine MUST NOT rewrite what a model returned. Stripping an illegal escape guesses at intent and fabricates data that no model produced.

A malformed envelope is a transient failure of the same class as a router timeout, and takes the same treatment (#892/#937, ADR-021): write `verdict=incomplete` with a `reason`, emit the diagnostic event, return rc=0, and let the cycle re-run the stage. `design_verify_cycle` is `max_iterations: 3, on_max: continue`, so the retry is bounded and an unconverged verdict still falls through to the operator.

### 7. A rejection says which check failed

`_llm_envelope_classify <json> [<gate>]` returns exactly one of `unparseable` | `schema` | `ok`, and `_llm_envelope_parse_error` surfaces jq's real complaint instead of discarding it through `2>/dev/null`.

The pre-existing message printed a fixed list of five requirements and identified none of them. During a week of migrating a *different* version number (`result_contract: 1 → 2`, #1819), "requires schema_version=1" read as a contract-version mismatch. The two numbering systems are unrelated — `schema_version` is the impact envelope's own format and has been 1 since June — but nothing in the error said so. A diagnostic that cannot distinguish "this is not JSON" from "this JSON is wrong" costs more than the bug it reports.

### 8. A re-ask says what was wrong and shows the reply (amended 2026-10-30)

§6 said a malformed reply is re-run; it did not say the re-run is told why. Each stage was re-run blind: plan's rejected plan.json was overwritten by `{outcome: unusable, reason: schema_violation}`, and a review lens was not re-run at all. On #1760 the correctness lens's reply held five findings, one of them a real bug, and broke on one unescaped quote; the findings were lost and the run stopped.

- **A reply that cannot be used is asked again once, at once, by the stage that rejected it.** The second ask is the same prompt, then what was wrong (§7's check, in plain words: jq's own complaint for a reply that is not JSON, the missing field or line otherwise), then the reply itself (`stage_prompt_reask`, `scripts/lib/stage-prompt.sh`). The model fixes what is named; it does not do the work again. This holds for every stage whose model answers in one reply: each review lens, issue-acceptance, monitor, design's coverage check and test-author's correspondence check.
- **A stage whose model writes a file keeps a rejected file for the next try, and the next try is told so** — what design does with its working copy (ADR-068 §8). Plan keeps a plan that fails its checks as `plan-rejected.json`; its result carries a numbered finding naming the check that failed and where the plan is, which reaches the next try under Previous work; its prompt says its last plan was rejected. A valid plan clears it.
- **A reply still unusable after the second ask makes the stage `unusable`**, and its result says what was wrong. A failed model call (time limit, turns, provider) is not asked again: those are the call's disposition, not the reply's form, and a review lens that does not finish stops the run (ADR-040, #1753).
- **A review lens keeps every reply it got**, in order (`lens-<id>-reply.txt`). Each lens re-asks inside its own member of the map group, so the lenses re-ask in parallel and none waits for another; the engine sums the group up once every member has finished, and stops the run then when any lens did not pass (ADR-040, #1753).

Enforced by: `tests/unit/stage-prompt-reask-test.sh` Q1–Q4 (the re-ask's content and order); `plugins/agent/review-lens/tests/review-lens-reask-test.sh` L1–L4 (L5 retired by #2679; a lens re-asks once with jq's complaint and its reply, a failed call is not re-asked, every reply is kept); `tests/unit/issue-acceptance-test.sh` SPEC-11; `tests/unit/monitor-v2-result-test.sh` RA; `tests/unit/design-coverage-test.sh` RA; `tests/unit/test-author-correspondence-test.sh` RA; `plugins/agent/plan/tests/plan-work-items-test.sh` *(removed with what it tested)* W10 (the rejected plan is kept, its check named, the next try told, a valid plan clears it).

## Consequences

- `impact_feedback_md` is removed from the impact schema, manifest, gate, and fallbacks. The `impact_feedback.md` output is deleted. Legacy envelopes that still carry the field (artifacts restored from a prior run's state branch) parse and are ignored, never rendered.
- `--markdown-fields` has no remaining caller. The ADR-028 escaping block it gates is now unreachable; it cited ADR-022, which has been **Retired** since #979 — a live prompt quoting a retired ADR as its authority.
- Stages still carrying free text stay in scope for follow-up: `plan.notes` is declared "optional caveats; empty string if none" and returned 1246 bytes of numbered prose in this same run — wrong by drift rather than design. `monitor.summary` is declared one-line and is unverified against real runs.
- Nothing enforces §1 yet. Until a lint fails a schema that declares a markdown-document field, this ADR is a habit rather than a rule, and the next stage added will reintroduce the blob without its author being wrong.

## Implementation Notes

The rule lands in three places, and none of them is the router. `core/router/route.sh` is shared with stages that legitimately return non-JSON — `design` writes `design.md` through the model's Write tool and returns prose — so a JSON gate there would break the one stage that already gets this right. The seam is the Pattern-1 envelope path in `scripts/lib/llm-agent.sh`.

Two helpers are added there:

- `_llm_envelope_classify <json> [<gate>]` → `unparseable` | `schema` | `ok`
- `_llm_envelope_parse_error <json>` → jq's own message, flattened and clamped to 300 chars

`_llm_envelope_parse_error` captures in full and trims in bash rather than piping to `head`: a bare `| head` is banned in every `.sh` file under `scripts/`, `core/`, `plugins/` and `tests/` as a SIGPIPE hazard (ADR-067, amended 2026-11-27) (`tests/unit/sigpipe-antipattern-guard-test.sh`, #1886), and that guard caught the first draft of this function.

`impact` parses through its own `_impact_recover_envelope_json` rather than the shared `_llm_envelope_parse`, and **that is deliberate, not duplication awaiting collapse.**

*Corrected 2026-08-31 (#1989).* This paragraph originally said the brace-scanning grammar "exists three times (`impact-prefilter.sh`, `plan-context.sh`, `llm-agent.sh`)" and called collapsing it follow-up work. Both halves were wrong. It exists **twice** — `_plan_recover_envelope_json` (`scripts/lib/plan-context.sh`) has been a one-line delegation to the shared helper since #944 — and collapsing the remaining two would be a **regression**.

The awk grammar in the two is byte-identical. The *selection predicate* is not:

| | rule |
|---|---|
| `_impact_recover_envelope_json` | count `has("schema_version")` bearers → require exactly one → **then** gate it (two-phase) |
| `_llm_recover_envelope_json` | count full-gate **passers** → require exactly one (one-phase) |

Given a valid envelope plus a `{"schema_version":1,"verdict":"banana"}` postamble — 2 bearers, 1 passer — impact fails closed while the shared helper **recovers the first object**. Collapsing therefore loosens impact in the accepting direction: a preamble *example* would be shipped as the verdict when the real answer is malformed. That is precisely the risk U6 exists to prevent, and `tests/unit/impact-envelope-recovery-test.sh` now asserts the divergence directly (U6/U6b), so a future collapse cannot pass silently.

`impact.envelope.malformed` is declared in `plugins/agent/impact/manifest.yaml` under `provides.events`, in the plugin's own namespace per ADR-001. The first draft named it `llm.envelope.malformed`, which the #1717 event-declaration audit rejected — correctly, since the emitting plugin owns the namespace.

Verification:

```bash
bash tests/unit/artifact-render-impact-test.sh              # narrative built from missing[]
bash tests/unit/impact-envelope-recovery-test.sh            # gate + classifier, #1833 payload as fixture
bash plugins/agent/impact/tests/impact-prompt-contract-test.sh
bash tests/integration/impact-pipeline-test.sh              # no sidecar is written
bash tests/integration/design-impact-cycle-integration-test.sh
bash tests/integration/impact-router-timeout-782-test.sh    # structured re-iterate signal
npm run test:unit && npm run lint
```

The #1833 reply is a permanent fixture: an envelope carrying `done\_sentinel` must classify as `unparseable`, not `schema`. Before this ADR it aborted the pipeline and reported a version requirement it had actually met.

## Amendment 2026-11-02 (#2460) — a reply is read in whole units

A model wraps long lines, and every reader of a reply took one line per item: a wrapped REQUIREMENT,
UNMET, REASON or ANSWER kept half its words, a list under its key as bullets was lost, and items were split on
`;`, so one holding a `;` became two. Every reader now joins the reply first (`zb_reply_join_v`,
`scripts/lib/reply-units.sh`): a line continues the one before it unless it is blank, follows a blank, or
starts a unit of its own (a `KEY:`, an ANSWER, a list item, LOOP_COMPLETE); a list straight under an empty
`KEY:` becomes one `KEY:` line per item. No reader splits an item on `;`: a reply gives one line per item.
The same holds for the design's own blocks: a SPEC, a test-file binding or a step that carries on to the next
line is read whole, and a binding naming two files is two files.

Enforced by: `tests/unit/reply-multiline-test.sh` J1–J3, Q1–Q7; `tests/unit/design-block-multiline-test.sh` *(removed with what it tested)* B1, B4 (B2 and B3, wrapped test-file bindings and build's scope list, retired by #2508);
`tests/unit/design-coverage-test.sh`.

## Amendment 2026-11-18 (#2567) — text a model wrote is read in whole units, design.md's questions included

What #2460 says of a reply holds for the text a model wrote into a file, where a reader takes it line by line: the `UNCLEAR` reader of `design.md` (`zb_unclear_lines_v`, ADR-069 §12) joins the file with `zb_reply_join_v` first, as every reader of a reply already does. On #1764 run 44417314654 design wrapped an `UNCLEAR` line's assumption onto the next line; the reader took the file one raw line at a time, and the run-status comment showed "assumed: Assumed:". Readers of design.md's fenced blocks (the acceptance block, the steps, WIRING, REMOVED) read the blocks as written and are not joined. In the join, a fence line is a line of its own: nothing joins it and it joins nothing, so a reader that tracks blocks still sees them. The lines inside a block join as anywhere else, so a reply that fences its answer is still read whole, and a fence never closed does not stop the joining. Only a check's `Decision:` answer (`ok`, `not-asked`, `contradicts`, `new-owner`, `unhandled`) starts a unit; prose that begins with the word does not — except after a question that holds its assumption (amendment 2026-11-28, below). Enforced by `tests/unit/reply-multiline-test.sh` J4 (a fence line its own; the lines inside joined), J5 (a fenced, wrapped ANSWER read whole; an unclosed fence), J6 (only a Decision answer starts a unit), (was `tests/unit/unclear-questions-shown-test.sh` Q6 — #2681: no reply or file is read for UNCLEAR lines; a question is a record — `tests/unit/old-forms-gone-test.sh` OG6) and `tests/unit/design-names-no-files-test.sh` N10 (a wrapped UNCLEAR line read whole).

## Amendment 2026-11-28 (#2648) — a Decision after a question is a unit of its own

The #2567 rule above — only a check's `Decision:` answer starts a unit; prose that begins with the word does not — has one exception, set in ADR-072 §3 (amended 2026-11-28, #2648): a `Decision:` line straight after an `UNCLEAR` question that holds its assumption (the form's `ASSUMED:` label, at a line's start (marks aside) or after a `|` in any case, or after a space in capitals or title case, or the old form's third field) starts a unit, so a design's decision is never read as the question's assumption. Before the assumption, it is the question's own words. Enforced by `tests/unit/reply-shared-forms-test.sh` [#2648/R4]; the #2567 rule itself by `tests/unit/reply-multiline-test.sh` J6.

## Amendment 2026-12-01 (#2675) — §1–§2: the shared record is the JSON form

ADR-077 defines the shared record: every statement a stage makes or answers is a record, kept as JSON through one library (amended 2026-12-02, #2677: in the stage's own records file, not one store). As each stage moves to it (#2677–#2680), stage-to-engine and stage-to-stage data is records, and a message names the records it carries and owes. A model still replies in plain lines, never JSON: the engine turns them into records (#2676). Until a stage moves, its reply is read as §1–§2 and the 2026-11-02 amendment say.

## Amendment 2026-12-01 (#2676) — §6–§8: the shared reply form and its parser

A stage that moves to records (#2677–#2680) reads its model's reply in ADR-077 §8's one plain-line form with `zb_rec_reply_take`, not a parser of its own. §6–§8 hold as they are: a malformed reply is asked again once, never repaired; the re-ask names each wrong line (a line not in the form, an unknown id, a missed owed answer, a change the rules refuse) and shows the reply (`stage_prompt_reask`); still wrong, the stage is unusable and says why. Until a stage moves, its own parser reads its reply as before. A store that cannot be read or written is not the reply's form (rc 3), and a failed model call stays the call's disposition (rc 4). A record another stage moved, or a field it set, while the model was asked is not the reply's form either: the re-ask names it with what it is now, so that answer is given again from there (ADR-077 §8), and a store that changed during the second call, with nothing else wrong, is rc 3, not unusable. Enforced by: superseded by the 2026-12-02 amendment below, whose tests hold §6–§8 for records.

## Amendment 2026-12-02 (#2677) — each stage's own records; the reply changes only them

There is no shared store: each stage keeps its own records in its own file (ADR-077 §1, §5), and a model's reply changes only that file. `zb_rec_reply_take <file> <message> <stage> <ask-fn> <prompt>` takes the stage's name, prefix and the kinds it creates, from its manifest. A line on the stage's own record moves or notes it; a line on another stage's record is an answer kept in the stage's own file. §6–§8 hold as the 2026-12-01 amendment says: a malformed reply is asked again once, naming each wrong line, then unusable (rc 2); what the model cannot fix (the file, the stage given, a message `zb_rec_message` did not make) is rc 3 before it is asked; a failed call is rc 4. Since only the stage writes its file, nothing it answers changes under it during a call, and the 2026-12-01 sentences about records moved during the call no longer apply. Enforced by: `tests/unit/record-reply-test.sh` P4 (problems named by line), P5 (asked again once, then rc 2), P6 (rc 3 before the ask; a failed call rc 4).

## Amendment 2026-12-16 (#2681) — §1, §7: no envelope is parsed

Every stage has moved to records (#2677–#2680): a model replies in the plain-line record form, and no stage parses a JSON envelope. The envelope code goes with ADR-028 (superseded by ADR-077): `_llm_envelope_parse`, `_llm_envelope_classify`, `_llm_envelope_parse_error`, `_llm_envelope_validate`, `_llm_recover_envelope_json` and `_llm_output_contract`. §1's rule, that an envelope field holds no markdown document, has no envelope left to hold, and `scripts/lib/lint-llm-envelope.sh` goes from `npm run lint`. §7 holds for the reply form: a reply line that is not in the form is named in the re-ask (§8, the 2026-12-01 amendment). Enforced by: `tests/unit/old-forms-gone-test.sh` OG2 (no envelope code or lint).

## Amendment 2026-12-16 (#2681) — the #2567 and #2648 amendments: no UNCLEAR line is written or read

A question is a record (#2678–#2680): a finding of type question, with the issue's words quoted under it, closed only by its raising stage's check from the issue's words (ADR-077). No prompt asks for an `UNCLEAR` line any more, so nothing reads one: the `UNCLEAR` reader of design.md (`zb_unclear_lines_v`) and the join's rule that a `Decision:` after a question holding its assumption starts a unit go, with the reply splitter's question handling (`scripts/lib/reply-units.sh`) and the old form (`UNCLEAR: <id> | <question> | <assumed>`). What the statements above say of writing, checking, judging, carrying or capping an `UNCLEAR` line is superseded; what they say of the outcome — a question quotes the issue, picks a reading, fails nothing, is shown to the people who can answer it, and only its raising stage's check retires it from the issue's words — holds for the question record.

The #2567 rule itself — only a check's `Decision:` answer starts a unit — holds. Enforced by: `tests/unit/old-forms-gone-test.sh` OG6 (no UNCLEAR line asked for or read; an old-form line is no question); `tests/unit/reply-multiline-test.sh` J6.
