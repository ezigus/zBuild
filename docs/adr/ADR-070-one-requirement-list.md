# ADR-070 — One fixed list of requirements per issue

**Status:** Accepted (2026-10-05); amended 2026-12-16 (#2681: no reply is read for UNCLEAR lines; a question is a record); amended 2026-12-15 (audit E: the check against the repository is intake's third call; issue-check is gone); amended 2026-12-15 (audit E, F15 §1: intake's check raises findings and never changes the list); amended 2026-12-14 (audit D2/D3, §1 §2: hydrate reads the issue and keeps its texts; intake takes them in and moves a requirement whose words are gone to rejudge); amended 2026-12-07 (#2678, §1: ids are the records file's; the numbering line and id check are gone); amended 2026-12-06 (#2678, §1 §2: the issue in numbered parts, no comments read; each requirement names its parts; the check answers in the record form; questions are findings); amended 2026-11-29 (#1608, §1 §2: a limit the issue no longer states can be removed); amended 2026-11-26 (#2629, §1: NOT-A-REQUIREMENT also for an item the issue does not state; §3: design's mapping is checked both ways); amended 2026-11-26 (#2614, §1: intake still reads only the issue; the issue is judged against the system by issue-check, ADR-074); amended 2026-11-20 (#2571, §1: what intake finds unclear in the issue is a question in the one form, kept in its result, and judged by its check each try); amended 2026-11-20 (#2569, §1: a missing requirement the check names is the issue's own sentences, checked; §2: the last list is a starting point, not the whole issue); amended 2026-11-16 (#2555, §1: an issue's ## Terms section reaches every stage word for word); amended 2026-11-15 (#2550, §1: an item the issue says not to do is a limit, kept with its "Do not"; intake numbers ids from its check's own count); amended 2026-11-12 (#2527, §1: intake's check is shown each removed item with its words and why, and is never told to name a listed id; §4: design's coverage check takes a quote from the issue's words too); amended 2026-11-08 (#2495, §4: the check looks both ways through the SPECs only, and does not judge the scope); amended 2026-11-09 (#2508, §4: design writes no scope block; what build changes is held to the requirements by issue-acceptance); amended 2026-12-05 (#2678, §1 §2: a limit's id is one of intake's RQ ids; an old LM limit is renamed when the list is read); amended 2026-12-05 (#2678, §1–§4: the list is intake's own records); amended 2026-12-05 (#2677: no old list is read; ids exactly next).
**Issue:** #2306
**Amends:** ADR-046 (design-gate gains C7), ADR-069 §2 (a requirement line may also carry ` covers: `)
**Related:** ADR-055 (inter-stage data contract), ADR-040 §5 (spec-coverage judges against the issue), ADR-066 (every ADR statement has a test), ADR-067 (prompts speak plainly)

## Context

Every stage read the issue's prose and decided for itself what it asked for. On #2035 the issue said "SPEC-2" and "SPEC-3", meaning assertion labels inside a test file. Design, spec-coverage and issue-acceptance read them as design's own SPEC numbers and matched on names instead of content. Three readers of the same prose produced three different requirement lists, and nothing mechanical could say whether the design covered the issue.

Identifiers taken from prose are not deterministic. The engine has to number the requirements itself, once, and every later stage has to read that one list.

## Decision

1. **Intake writes one numbered list.** For an issue run, intake writes `artifacts/requirements.json`: `{"schema_version":1,"source":"checkboxes"|"title","requirements":[{"id":"R-1","text":"…"},…]}`. The source is every checkbox line of the issue body (`- [ ]` or `- [x]`, any bullet, any indent, under any heading), outside code fences, numbered R-1, R-2, … in order by code. The words are kept as written (control characters removed, ends trimmed); an identifier in them, such as `SPEC-2`, is text, never an id. An issue with no checkbox has one requirement, R-1: its title and the body's first paragraph, with `"source":"title"`. Comments are not read for the list.
2. **The list is a declared output, and only an issue has one.** intake's manifest declares the output `requirements` (`${artifact_dir}/requirements.json`, `required: false`), and design, design-gate, spec-coverage and issue-acceptance declare it as an input (`required: false`), so it reaches them through the engine's input index (ADR-055 §1). A goal run writes no list, and intake removes a list an earlier run left in the artifact directory (amended 2026-12-05, #2678: intake's records are never removed — its result says the pass wrote no list, and no stage then reads them as this run's).
3. **Design maps every requirement; a script checks it.** Design is shown the list and ends each SPEC line with ` covers: ` and the ids it covers, before any ` evidence: ` (`SPEC-1[code]: <behaviour> covers: R-1 R-3`). The parser (design's reader, `plugins/agent/design/lib/reader-contract.sh`) keeps the covers part out of the requirement's text and its evidence, in either order, and `acceptance_spec_covers` returns the ids. The design-gate (C7, no model) fails a design when any R in the list is covered by no SPEC, whatever the SPEC's status — an already-done requirement is covered by a `[done]` SPEC — and names each uncovered R with its words (`REQUIREMENT_NOT_COVERED`). With no list, the check is skipped.
4. **The judges judge the list.** spec-coverage and issue-acceptance are shown the list (each `- R-n: <text>`) beside the issue text, judge every R by its words, and name a gap by its id and words. The issue text stays as context for what a requirement means. With no list, they read the requirements from the issue as before.

## Consequences

- Requirement ids are the same for every stage of a run and are never read from prose, so "SPEC-2" in an issue can no longer be mistaken for design's SPEC-2.
- A design that drops a requirement fails before build, by script, and the message names the requirement — spec-coverage no longer has to be the first to notice.
- An issue with no checkboxes becomes one broad requirement; writing the acceptance list as checkboxes is how an issue author gets each item checked on its own.

## Implementation Notes

- `plugins/agent/intake/lib/requirements.sh`: `_intake_requirements_json` (one jq program) and `_intake_write_requirements`; `plugin.sh` calls it after a successful fetch.
- `plugins/agent/design/lib/reader-contract.sh`: `_acceptance_spec_line` sets `_ACC_SPEC_COVERS`; `acceptance_spec_covers`. `plugins/agent/intake/lib/reader.sh`: `acceptance_requirements_list` renders the list for prompts (moved 2026-12-07, ADR-077: each stage's reader in its plugin).
- `plugins/tool/design-gate/plugin.sh`: C7 collects the covers ids while reading each SPEC's status (no extra fork per SPEC).

## Amendment 2026-11-01 (#2445) — §1: a model writes the list, a second checks it; §4: the design check looks both ways

**§1.** Intake took only checkbox lines, so an issue that wrote its requirements as a numbered list or as
prose became one requirement (#2443's five changes reached every check as a single R-1). Intake now writes
the list with a model call given only the issue — its requirements in the issue's words, one per line — and
a second call, given the issue and the list, names what the list misses; that is added. Each call has one
turn (`config.router.max_turns: 1`), so neither can open the code. The engine still numbers the list R-1,
R-2, … and `"source"` is `"model"`. A call that fails ends intake with that call's outcome, so the engine can
run it again, and no list is written. The checkbox scraping is gone.

**§4.** Design's coverage check also looks the other way: every SPEC or scope entry that commits to
something the issue does not ask for, or contradicts it (`OUTSIDE:`). It is always shown the design's scope,
and for each `[done]` SPEC the lines its evidence points at, and names each one whose code does not do what
it says (`DONE_WRONG:`, ADR-069 §2). Each item is a finding design must fix, whatever the coverage verdict.
*Amended 2026-11-08 (#2495):* the scope is no longer judged; see the amendment below.

## Amendment 2026-11-01 (#2448) — §1: intake's calls have no tools

Each of intake's two calls has one turn and no tools (`config.router.tools: none`, ADR-017 §11): it is given the issue and answers in its reply. One turn alone did not keep it out of the code. With its tools on, try 1 on #1805 spent its turn on a tool call and ended `out_of_turns`.

## Amendment 2026-11-02 (#2460) — §1 §2: intake starts from its last list and says what changed; one item per line

Over the same issue text intake listed 17, 15, 15, 14 and 16 requirements in successive runs of #1805 — its
check call finds different misses each time — and said nothing; on run 41546214211 the two it added made
design's first try fail.

- **§2: the last run's list is kept in hand, never read as this run's.** intake's writing call is shown it and
  told to start from it — keep each requirement the issue still states, in the same words; add any it misses;
  leave out any the issue no longer asks for. The latest list is the one kept.
- **§2: intake says what changed.** Its result carries `requirements_changed` (`added`, `removed`, by their
  words) and its summary says "the requirements changed since the last run", naming each, or that they are
  the same as the last run's.
- **§1: one item per line.** The check answers one `MISSING:` line per requirement it finds missing; a reply is
  read in whole units (`scripts/lib/reply-units.sh`), so a requirement that wraps, or holds a `;`, is one.

## Amendment 2026-11-03 (#2462) — §1 §2: each id describes its requirement and never moves; a removal says why

Ids were positions (R-1, R-2, …). On #1805 run 41582195372 intake's second try wrote 14 requirements instead
of 16, in a new order, so every R-n named a different requirement than design's kept work did, and design
spent three tries on numbering alone. That try had never seen the last list: intake deleted it at the start
of the first try, which then failed. The first try had been shown the list as bullets and answered in bullets.

- **§1: an id describes its requirement.** It is a code of 3 or 4 capital letters or digits, starting with a
  letter, that says what the requirement is about, a dash, and a number (`LOOP-1`). The model writes it on each
  line, `REQUIREMENT: <id> <words>`, and the check call writes `MISSING: <id> <words>`. Nothing in the engine
  names a code, so the same holds on any repository. An id the issue's own text writes is refused (#2035);
  `requirements.json` records those ids under `issue_ids`, so design refuses them as SPEC ids without reading
  the issue again.
- **§1: an id never moves.** A kept requirement keeps its id. A new one's number is one more than the highest
  its code has ever had, removed ids counted — never a gap a removed one left, and never one that skips a
  number. A REMOVED line names an id the last list had (`ID_REMOVED_UNKNOWN`). A dropped requirement is
  answered `REMOVED: <id> — <why>`; `requirements.json` keeps it under `removed` (id, words, reason), carried
  from run to run, so no later list uses it again. The rules are `scripts/lib/item-ids.sh`'s, checked by the
  engine; a reply that breaks one is asked again once with what was wrong (ADR-060 §6), then is `unusable`.
- **§1: one pool.** A requirement's code is never a SPEC's (ADR-069 §1, amended 2026-11-03).
- **§2: the last list is shown with its ids, in the form the reply is written in,** with the ids already
  removed.
- **§2: the last list stays on disk until this run's replaces it.** A try that fails leaves it for the next
  try; a pass that writes no list (a goal run) says so in its result (`data.no_requirements`; amended 2026-12-05, #2678: before, it removed the list), so no stage reads the last list as this run's. A try that fails keeps what the last list was written from (`input_fp`, terms, issue ids) in its result.
- **§2: intake says what changed by id.** `requirements_changed.added` lists `{id, text}`, `.removed` lists
  `{id, text, reason}`; the summary names each, with the reason.

## Amendment 2026-11-06 (#2477) — §1 §2: the list is kept while nothing it is written from changed

intake asked its model to read the issue on every run. On #1805 run 42127743259 it added a requirement to an
issue nobody had changed, and design lost a try renaming a SPEC for it.

- **§1: the list records what it was written from.** Intake's result carries `input_fp` (amended 2026-12-05, #2678; `requirements.json` carried it before), the fingerprint
  (`judge_fp_v`) of the engine (`judge_engine_v`), the issue as the calls are shown it (title and body), and
  intake's own instructions as written (`_ireq_write_own`, `_ireq_check_own`, `_ireq_limits`). Since
  2026-12-06 (#2678, below) the issue is its body as shown, in numbered parts; no stage reads its comments.
- **§2: an unchanged list is kept, with no model call.** When the last list's `input_fp` is this run's,
  intake keeps that list as it is, makes neither call, emits `intake.requirements.kept`, reports nothing added
  or removed, and its summary says the issue is unchanged and its requirements were kept. A list with no
  `input_fp`, a change to the issue's words, to intake's instructions, or another engine, writes it again.

## Amendment 2026-11-06 (#2476) — §1: intake keeps the one pool of ids, and a note about the work is not a requirement

#2462 made a requirement's code never a SPEC's, but only design's check held the rule. On #1805 run
42127743259 intake added a requirement DISP-1 while design's SPEC DISP-1 existed, so design had to rename a
SPEC that had not changed (DISP-1 to DSPK-1), breaking "ids never move", and its first try failed for it. The
same run listed the issue's "Order: do not run this in parallel with #1714" as ORDE-1, which no code or test
can show, so it stayed UNSURE in every round.

- **A new id never takes the other pool's code; a kept id stays.** Intake reads the codes the last design's
  SPECs use, removed ones counted (`_ireq_design_codes_v`, finding the design by its acceptance block), and
  refuses a NEW requirement with one through its re-ask. Design refuses a NEW SPEC with a requirement's code.
  An id the last list already had is never held to it: the side that just took the code is the one that
  changes. One rule set for both (`zb_ids_check_v`, `zb_id_codes_v` in `scripts/lib/item-ids.sh`).
- **A note about how or when to do the work is not a requirement.** The writing call is told so: the order to
  do it in, what not to run it alongside, when to start it. The check call may answer
  `NOT-A-REQUIREMENT: <id> — <why>` for a listed item; it leaves the list and is kept as removed with its words
  and the reason, so it never comes back. One for an id the list does not have is asked again.

## Amendment 2026-11-06 (#2480) — §1: intake says which codes it held the one pool to

On #1805 run 42229975998 no requirement took a SPEC's code, but nothing showed whether intake had read the last design's codes at all. Intake now leaves `intake.requirements.design_codes` each time it writes its list, with `codes=` the codes it read and `design=` the file it read them from, both empty when there was no design.

## Amendment 2026-11-06 (#2482) — §1: every requirement id starts with intake's prefix

- Every requirement id starts with intake's `id_prefix` (`RQ`, ADR-001): `RQLOOP-1`. intake's calls are given the prefix from its manifest. A reply whose id lacks it is asked again with a plain sentence naming the prefix (ADR-060 §6).
- A requirement and a SPEC can no longer have the same id. So intake no longer reads the last design's SPEC codes, and its `intake.requirements.design_codes` event (#2480) is gone. Amendments #2476 and #2480 above are replaced by this one as far as the one pool goes. Their rule on notes about the work stands.

## Amendment 2026-11-07 — §1: a requirement names the issue's items by their ids; §4: the design check is shown the issue

On #1805 run 42340358110 one requirement read "Tests for R1–R5 must use a cycle", in the issue's words. R1–R5
are the issue's own names for its items, and no later stage is shown which items they name. Design's coverage
check was told the issue was "under Previous work", where it was not. It took R1–R5 for `RQRES-1`…`RQRES-5`,
the ids that looked like them, and refused a SPEC that covered R3 and R4. Design lost its last try to it.

- **§1: an issue's name for its items becomes the ids.** A requirement that refers to another of the issue's
  items by the issue's own name for it (R1, R1–R5) is written with the ids of the requirements it means. The
  issue's names are read from the issue: a line that starts, after any bullet, number or heading mark and any
  bold, with one to three capital letters and a number, then a stop (`- **R1.** …`). A requirement whose words
  write one is asked again, once, naming it (ADR-060 §6). A word the issue does not use as a name, such as S3,
  is not one.
- **§4: the design check is shown the issue.** As §4 says, it judges the list beside the issue's own words. They
  are found among the stage's inputs by what they are (`earlier_issue_text`, ADR-055 §1). It is shown them
  only when it judges the requirements; with no issue, its prompt claims none.

## Amendment 2026-11-08 (#2495) — §4: the check looks both ways through the SPECs only

On #1805 run 42439063480 design's first try ($2.26, 8 minutes) failed on a scope line whose own reason said the
entry "raises no concern". #2491 gave each scope entry a verdict word, but the judging itself costs more than it
finds.

- **The scope is a prediction** (ADR-030): it is written before any code exists, and build may widen it.
- **A design that goes beyond the issue does so in a SPEC,** and every SPEC is already judged `outside` when the
  issue does not ask for it. So the check is no longer shown the scope to judge, and answers no line for it; a
  `SCOPE:` line in its reply is ignored. *(#2508: design no longer writes a scope block, and C1 is gone — see
  below.)*

## Amendment 2026-11-09 (#2508) — §4: no scope block; the change is held to the requirements after it is made

Design writes no scope block and names no test file (ADR-069 §11, ADR-030 §8): a list written before any code exists was wrong often enough to end runs. The other direction of §4 — something the change does that the issue does not ask for — is now judged on the change itself: issue-acceptance names each part of the change no requirement asks for, as a finding for build (ADR-072 §3). A requirement design does not understand is written as an `UNCLEAR:` line with the assumption it went on with (ADR-069 §12), so the requirement list stays the one list every stage reads, and its open questions are shown to the people who can answer them.

## Amendment 2026-11-12 (#2527) — §1: the check sees what was removed; §4: a quote may be the issue's words

On #1805 run 43130129438 two answers that were right were lost to what the checks were shown and held to.

- **§1: intake's check is shown each removed item with its words and why it was removed,** not only its id, and told that an item already removed needs no line. It was shown only the ids, so it did not see that the note "tests must use a cycle" was already removed; it named the note again under a new id, `RQTEST-2`.
- **§1: a `NOT-A-REQUIREMENT:` line for an id the list does not have is asked again with "that is not in the list, so leave that line out"** — never "name only a listed id". Told to name a listed id, the check named `RQRESU-4`, a requirement the issue states, and it left the list.
- **§4: design's coverage check's quote for an uncovered requirement may be the requirement's words or the issue's,** as issue-acceptance's already may (§4). The check is shown both; it quoted the issue's "(an automatic resume does not count)", which intake had left out of RQFROM-4, and its answer — that no SPEC covered the case — was thrown away.

## Amendment 2026-11-15 (#2550) — §1: a limit keeps its "Do not"

On #1764 run 43735596812 the issue said "Do not build: a check of a CI job's status through the GitHub Actions API; a 'do I still hold the claim' check before each stage". Intake's check found both, but the list stored them as "a check of a CI job's status …" — a thing to build — and design, which never reads the issue, built both.

- **§1: an item the issue says not to do or not to build is a limit**, written `LIMIT: <id> Do not …` by either intake call and kept in the list with `limit: true`. Its words start with "Do not", "Don't" or "Never"; a LIMIT line that does not is asked again. A limit takes an id like a requirement, and is kept, removed and numbered the same way.
- **§1: a limit is not a requirement.** `acceptance_requirements_list` leaves it out; `acceptance_limits_list` lists the limits. Design is shown them as what the change must not do (ADR-069); issue-acceptance judges each against the change (ADR-072 §3).
- **§1: a limit stays a limit.** The check may not drop one as `NOT-A-REQUIREMENT` (that line is refused and asked again), and an id keeps its kind from the last list: a limit written back as a `REQUIREMENT:`, or a requirement as a `LIMIT:`, is asked again (lens review on #2550).
- **§1: intake's summary counts and lists the limits apart** from the requirements. An answer that still breaks a rule after it is asked again ends intake naming that rule.
- **§1: intake's prompts give each code's highest number** from the function its id check uses (`zb_ids_highest_line_v`, `scripts/lib/item-ids.sh`), and state no rule of their own (ADR-069 §1).

## Amendment 2026-11-16 (#2555) — §1: an issue's terms travel with its requirements, word for word

On #1764 run 43772987273 the issue said "that run's progress comment (ADR-064)". Intake's requirement kept "the run's progress comment" and dropped "(ADR-064)", which said which comment. Design, which never sees the issue, defined it as a new comment, and the coverage check, with only design's definition before it, answered "covered" on every try.

- **§1: intake copies the issue's `## Terms` section word for word** into its list, as `terms`, with no model (`_ireq_terms_v`, `plugins/agent/intake/lib/requirements.sh`): the lines under a `## Terms` or `### Terms` heading (any case, a colon allowed), up to the next heading. A heading inside a code fence is text, and a CRLF body's carriage returns are dropped. An issue with none has no `terms`. A list kept from an earlier run gets the terms of the issue as it is now.
- **§1: every stage that is shown the requirements is shown the terms** (`acceptance_terms_v`, which forks nothing for a list without terms): design, its coverage check, test-author and issue-acceptance. Design is told to use each term as the issue defines it; the coverage check is told that a SPEC using a term differently from its definition contradicts it.

## Amendment 2026-11-20 (#2569) — §1: a missing requirement is the issue's own sentences; §2: the last list is a starting point

On #1764 run 44530053809 intake's writing call, told to start from its last list, copied its 19 old requirements and missed the new R6. The check caught R6, but wrote it as four paraphrased pieces ("The coordinator's claim hook adds the `zbuild:claimed` label", …), and none kept R6's main point: the engine claims and releases only through the claim coordinator's hooks, called through the plugin registry. Nothing checked the rule that a missing requirement is written in the issue's words.

- **§1: a `MISSING:` line is the issue's own sentences, copied as written** — the whole sentence or item, never a paraphrase and never a part of a sentence. Spacing and the marks the judges' quote check sets aside (`*`, `_`, backticks, quote marks, `_judge_marks_v`, ADR-072 §3) do not count, nor do commas and semicolons, nor a stop at the end. A paragraph's lines are one text: a sentence the issue hard-wraps is one sentence, and only a blank line, a list mark, a heading, a table row or a code fence ends a unit. A list item's sentence starts after its bullet, checkbox, number and the issue's own label (`- **R6.** `); its continuation lines and its sub-bullets are part of the item, so the item with its sub-points, written with or without their marks, is whole, and its lead-in alone is a part. A line that writes the list's ids where the issue names its own items (as the check is told to) is still whole sentences of one item in order: each id and each issue label (`R6`, `R1–R5`) reads as one placeholder, and ids joined by "and", "or", "to" or a dash as one. The issue is made ready for the comparison once a call, not once a line (`_ireq_issue_norm_v`, `_ireq_in_norm`, `plugins/agent/intake/lib/missing-quote.sh`; #2569 review: a 195 KB issue took 5 s a line, a 1 MiB one 171 s). A line that is not the issue's words is refused and asked again once, saying so, as intake's other answers are. Still not, it does not stop the run: it is kept as the check wrote it, and intake's result names it — `data.notes` and its summary: "<id> is not in the issue's words: "<text>" — kept as the check wrote it". A `LIMIT:` line is not held to it: its "Do not" may be intake's.
- **§2 (amends #2460): the last list is a starting point, not the whole issue.** The writing call is told to read the whole issue for every requirement it states, and add each one the old list does not have.

## Amendment 2026-11-20 (#2571) — §1: what intake finds unclear is asked, and judged each try

Intake paraphrased an unclear requirement silently: nobody could see which reading the list went on with, and nothing asked again whether the issue had since settled it. Intake reads the issue directly, so it asks the issue's owner as design does (ADR-069 §12, amended 2026-11-20).

- **§1: the writing call may raise a question in the one form,** `UNCLEAR <id> | "<the issue's words>" | <the readings> | ASSUMED: <the reading chosen>`, told the shared rule (`ZB_UNCLEAR_RULES`); the requirement is still written in the issue's own words. Each line is held to the form against the issue by the shared validator (`zb_unclear_check_v`): a line with no assumption, missing its quote or readings, or quoting words that are not the issue's is asked again with intake's re-ask, saying what is wrong. Still bad after the re-ask, it is left out and intake's result notes it; the run goes on.
- **§1: intake's questions live in its result,** `data.unclear` (`zb_unclear_result_json_v`) *(amended 2026-12-16, #2680, ADR-077: they live in its records only, which every report reads)*, and so reach the run report, the run-status comment and the PR description. A try that ends before its check judged them (a failed call) keeps the questions it carried, so the next try still has them, and so does a pass that writes no requirement list (the issue could not be read and a placeholder goal is allowed, a goal given instead of an issue, a list that could not be written): its check never judged them. An unchanged issue asks no model and keeps them as they are.
- **§1: intake's check judges every question intake carried** from its last result, in the same missing-requirements call, shown through the shared block (`zb_unclear_judge_block_v`) and read by the shared reader (`zb_unclear_answers_v`): `answered` (the issue's words quoted, checked against the issue) or `not needed` drops it, and intake's result records it as every stage records a question it retires — `data.unclear_dropped`, its id, how it was retired, its WHY, its QUOTE and the question (`zb_unclear_dropped_json_v`) *(amended 2026-12-16, #2680, ADR-077: closed in its records with them; no copy in its result)*, so the reports show it as retired; `open` keeps it. A question with no usable answer is asked again with the check's re-ask, naming it; still none, it is kept, never lost. Only intake's own check retires intake's question; a new question with the id of a carried one is not added twice.

## Amendment 2026-11-24 (#2603) — §1: intake sorts a "do not"; a limit's id starts with LM; a wrong id is answered with a corrected one

On #2533 run 45387034249 intake stopped. The prompt called a limit "not a requirement" yet gave it the requirement prefix, and the model wrote limit ids `LIMSCOPE-1`, `LIMIT-OUT1`, `CONC-1` and `SCOP-1`. Each message missed the point: one said "has no id", one "every requirement id starts with RQ", and one went on about old numbering and REMOVED lines.

- **§1: intake sorts a "do not":**
  - something the change must keep doing, which a test can show, is a requirement ("the old rules stay" → `RQRULE-1 The old rules keep working`);
  - a note that another issue covers something is left out;
  - something the change must not build, which no test can show was not built, is a limit, keeping its "Do not".
- **§1: a limit's id is one of intake's `RQ` ids** (`RQSCOP-1`), from the one pool requirements are numbered in; its `limit: true` says it is a limit (amended 2026-12-05, #2678, decided with the user: a records file holds one prefix, ADR-077 §4; #2603 gave limits the prefix `LM`, which ends). A requirement and a limit are never given one id. Readers tell a limit by `limit: true`. The kind is this answer's own; a limit from the last list made a requirement, or the other way, keeps its kind or takes a new id (#2550).
- **§1: a wrong id is answered with what is wrong and a corrected id** (`zb_id_plain`, shared with design):
  - "CONC-1 does not start with RQ — write it as RQCONC-1";
  - "RQCLAIM-1's code CLAIM has 5 letters; it needs 3 or 4 — for example RQCLM-1";
  - "LIMIT-OUT1 is not in the id form: … — for example RQOUT-1".

  A corrected id takes its code's next free number. A number with a leading 0 is named as the fault. A token that looks like an id (all capitals, or with a digit, such as `LIMIT-OUT1`) is read as an id in the wrong form, so it is never "has no id"; a hyphenated first word ("Read-only …") is not.

## Amendment 2026-11-26 (#2614) — §1: the issue is judged against the system by a stage of its own

- **§1: intake still answers from the issue alone** (#2448). Whether each requirement still holds against the system as it is — already true, against an ADR, about something removed — is judged after intake by `issue-check` (ADR-074), which reads the code, git and GitHub.

## Amendment 2026-11-26 (#2629) — §1: an item the issue does not state; §3: both ways

- **§1: intake's check gives `NOT-A-REQUIREMENT: <id> — <why>` also for a listed item the issue does not state** — no sentence of the issue asks for it — as well as for a note about how or when to do the work; it leaves the list, kept as removed (ADR-075 §3). A limit is still never dropped that way: the line is refused and asked again (§1, #2550).
- **§3: design's mapping is checked both ways.** Every requirement has a SPEC (C7), and every SPEC names in its `covers:` an id intake listed (`SPEC_COVERS_NOTHING`, `SPEC_COVERS_UNKNOWN`, ADR-075 §2).

## Amendment 2026-11-29 (#1608) — §1 §2: a limit the issue no longer states can be removed

On #1608 run 46297173695 intake stopped: both tries answered `REMOVED: LMSCOP-1 — <why>` for a limit the edited issue no longer stated, and both were refused as dropping it. A removed id was sorted by this answer's limits, and a limit being removed is not in this answer.

- **§1 §2: a REMOVED id is checked with the limits when it is a limit in this answer, or was one, under an `RQ` id, in the last list** (amended 2026-12-05, #2678; before then, `LM`). Removing a limit the issue no longer states is answered as a requirement's removal is: `REMOVED: <id> — <why>`, kept under `removed`.
- **§1: a limit the issue still states is not removed.** The writer's `REMOVED:` for an old limit is refused while the limit's words are in the issue ("<id> is still in the issue … — keep it"). Limits are written in intake's own words, so that check sees only a limit the issue states word for word; the check call therefore answers for every limit the writer removed, shown it under `REMOVED LIMITS` with its words: `GONE: <id> — <how the issue changed>`, or `STILL: <id>`, which puts the limit back under its own id, once, and not when the list already has its words as a limit under another id (a requirement with its words does not count). Each limit is answered by its own id, the line read as the reply's other labels are (a bullet, bold or closing full stop aside). A check reply that answers a removed limit with neither, or a `GONE:` that does not say how the issue changed, is refused and asked again (`plugins/agent/intake/lib/previous-list.sh`, which also holds the last-list loader).

## Amendment 2026-12-05 (#2678) — §1 §2: the list is intake's own records

Each stage keeps what it states as its own records (ADR-077), and `requirements.json` was one more form beside them.

- **§1: intake's list is its records** (`intake-records.json`, ADR-077 §5): each requirement and limit a record of kind `requirement` under the id intake gave it (ADR-077 §4: the number given), a limit's `limit` field true; a removed one moved to `removed`, its why with the move. `requirements.json` is no longer written or read.
- **§1: what is no requirement travels in intake's result:** the list's `input_fp`, the issue's terms and the ids the issue writes (`data.input_fp`, `data.terms`, `data.issue_ids`).
- **§2: a requirement in new words keeps its id:** intake moves it (`open` to `rejudge`, `rejudge` to `open`; ADR-077 §7), the new words with the move, so the statuses given before stop counting; every stage is shown a record in its latest words.
- **§3 §4: every reader reads the records:** the requirement and limit lists (`acceptance_requirements_list`, `acceptance_limits_list`), design's checks, the terms (`acceptance_terms_v`, from intake's result); a stage finds intake's records by what they hold (`earlier_requirements`).

## Amendment 2026-12-06 (#2678) — §1 §2: numbered parts, no comments, the check in the record form, questions as findings

Decided with the user (2026-12-06). No requirement named where in the issue it came from, so an edit left every requirement standing or none.

- **§1: the issue is read as its body, in numbered parts** (`plugins/agent/intake/lib/texts.sh`): its title its first part, then each heading, list item (with the lines that carry it on), paragraph and code block. Each version is an issue-text record (ADR-077); both calls are shown the parts numbered `[P1]`, `[P2]`…, and the list's `input_fp` covers the body as shown.
- **No stage reads the issue's comments** (decided with the user 2026-12-06): intake fetches the title and body only (`gh issue view --json title,body`), and its goal text carries no comments (#1729 had added them).
- **§1: each requirement names the parts it came from:** a writer's line ends `(from P3 P7)`; one that names no part, or a part the issue does not have, is asked again. Its record's `source` holds them (`<issue-text id>:<part>`).
- **§2: a requirement whose parts changed is judged again,** as for new words (moved `open` to `rejudge`, `rejudge` to `open`), though its own words did not change, taking its new source; one whose part only moved place is untouched — its source still names the same words, and the statuses given to it still count.
- **§1: the check answers in the record form** (`plugins/agent/intake/lib/check.sh`, over `zb_rec_reply_ops_v`): the list is written to intake's records first, and the check is shown it as records; a requirement it misses is a new record in the issue's own words with `source:` lines (`limit: true` for a limit), under the next number of its code; one that is no requirement is moved to `removed`, saying why; `LOOP_COMPLETE` alone changes nothing. Held to intake's rules before it is written: a limit is never removed, a new requirement names parts the issue has, its words are the issue's (asked again once; still not, kept and noted).
- **§2 (#1608, restated): a limit the writer removes stays open for the check,** named under LIMITS THE WRITER REMOVED: the check removes it, saying how the issue changed, or leaves it, which keeps it (a removed record never comes back). Removed twice, it is named once; its words listed again as a limit under a new id, the removal is an ordinary one. The GONE/STILL lines go.
- **The check's line forms go:** `MISSING:`, `NOT-A-REQUIREMENT:`, `GONE:` and `STILL:` are no longer written or read; the statements of the earlier amendments that name them (#2476, #2527, #2550, #2629, #1608) hold in the record form: a missing requirement is a new record in the issue's words, an item that is no requirement is moved to `removed` with its why (an id the list does not have is refused by the shared reader, "not in this message", never "name a listed id"), a limit is never removed by the check unless the writer removed it.
- **§2: a try that wrote its list and then failed** (its check call, its records write) carries no fingerprint, so the next run asks again: its records hold a list no check saw.
- **§1 (#2571, restated): intake's questions are findings** (type `question`) in its records, about the issue text that holds their words; one already open with the same words is not raised again; the check closes one, saying `answered: <the issue's words that answer it>` (held to the issue's words) or `not needed: <why>`, and may make no other move on it. Intake's result carries the open ones (`data.unclear`, under their ids) and those closed this try (`data.unclear_dropped`) *(amended 2026-12-16, #2680, ADR-077: it carries neither; the reports read its records)*.

## Amendment 2026-12-07 (#2678) — §1: the records file numbers ids

Intake's requirements are its records (ADR-077): a model writes a code and never a number, and the records file gives the next. The prompts' numbering line (`zb_ids_highest_line_v`), the id check (`zb_ids_check_v`) and the corrected-id wording (`zb_id_plain`) described above are gone with the old list.

## Amendment 2026-12-14 (audit D2/D3) — §1 §2: hydrate reads the issue; intake takes it in

Decided with the user 2026-12-14 (ADR-077, the audit D2/D3 amendment).

- **§1: hydrate reads the issue, not intake.** The title and body (never a comment, `gh issue view --json title,body`) are read by hydrate at the start of every run and kept as its `issue-text` records, split into numbered parts as before (`plugins/tool/hydrate/lib/texts.sh`, moved from intake). Intake is shown hydrate's parts (`[HYTEXT-2:3]`), writes its requirements' sources against them, and states `holds` on each text it took in. It never asks GitHub; an issue run whose issue no stage read stops `misconfigured`.
- **§2: an edit is taken in by intake itself.** Intake moves a requirement whose words are no longer in the current text to `rejudge`, its source pointed at the current text, before its calls (`_ireq_rejudge_write`); only the raiser moves its record. Intake runs, inside `delivery_loop`, when the text changed, a finding is meant for it, or a requirement it left in `rejudge` waits on it. An edit made mid-run is read by the next run.

## Amendment 2026-12-15 (audit E, F15) — §1: intake's check only checks
- **§1: intake's check never changes the list.** It raises a finding — `missing` (a requirement or limit the issue states that the list lacks, quoting the issue), `misread` (a listed item that says other than the issue), `not-asked` (an item no sentence of the issue asks for) — and the writing call fixes the list on its next turn, answering each. A check that writes a requirement is refused. The `NOT-A-REQUIREMENT:` line of the 2026-11-20 amendment is now a `not-asked` finding.
- **§1: the check owes a status on every requirement.** Each open requirement gets `holds` or a finding about it. A reply that leaves one with neither is asked again once, naming each it owes; still none, intake is unusable. A finding of the check's left out for its quote (ADR-077, F14) is not judged: intake is unusable, and an earlier finding it would have raised again is not closed by it.

## Amendment 2026-12-15 (audit E) — §1: intake judges its list against the repository too

Decided with the user 2026-12-15. The 2026-11-26 amendment's stage of its own is gone: after its writing call and its words check settle the list, intake's third call, the **repository check**, judges each requirement against the repository at the commit the run's branch began from (ADR-074, amended 2026-12-15). The writing call and the words check still answer from the issue alone, with no tools; only the repository check reads files and git.

## Amendment 2026-12-16 (#2681) — §1: no UNCLEAR line is written or read

A question is a record (#2678–#2680): a finding of type question, with the issue's words quoted under it, closed only by its raising stage's check from the issue's words (ADR-077). No prompt asks for an `UNCLEAR` line any more, so nothing reads one: the shared rule (`ZB_UNCLEAR_RULES`, `ZB_UNCLEAR_FORM`), the line readers (`zb_unclear_lines_v`, `zb_unclear_lines_text_v`, `zb_unclear_list_v`), the validator (`zb_unclear_check_v`), the judge block and answer readers (`zb_unclear_judge_block_v`, `zb_unclear_answer_v`, `zb_unclear_answers_v`, `zb_unclear_finding_v`) and the carry cap (`zb_unclear_cap_v`) go, with the reply splitter's question handling (`scripts/lib/reply-units.sh`) and the old form (`UNCLEAR: <id> | <question> | <assumed>`). What the statements above say of writing, checking, judging, carrying or capping an `UNCLEAR` line is superseded; what they say of the outcome — a question quotes the issue, picks a reading, fails nothing, is shown to the people who can answer it, and only its raising stage's check retires it from the issue's words — holds for the question record.

## Enforced by

- Amendment 2026-12-15 (audit E: the repository check is intake's third call) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC25 (after the words check; its outcome intake's), IC10 (only it reads files and git)
- §1 amendment 2026-12-15 (audit E, F15: the check only checks) → `tests/unit/intake-requirements-model-test.sh` I2, I4, I9 (still open after the second turn: unusable), I10 (a check that writes a requirement: asked again, then unusable); `tests/unit/intake-reply-form-test.sh` IR7; `tests/unit/intake-process-notes-test.sh` P4; `tests/unit/limits-test.sh` LM1, LM9
- §1 amendment 2026-12-15 (audit E, F15: a status on every requirement) → `tests/unit/intake-requirements-model-test.sh` I11 (asked again naming each owed, then unusable; a status on each passes), I12 (a finding left out for its quote: unusable, not judged), I13 (a left-out finding closes nothing)
- Amendment 2026-12-03 (#2677) §1 (a limit is a requirement under intake's own prefix: its id since 2026-12-05, #2678; its record when intake moves to records) → `tests/unit/record-file-test.sh` F2 (a records file holds one prefix: a code of another is refused), `tests/unit/limits-test.sh`, `tests/unit/record-file-test.sh` F1 (#2678: a limit is a record of intake's)
- §1 §3 amendment 2026-11-26 (#2629: an item the issue does not state; both ways) → `tests/unit/trace-rule-test.sh` T5, T4

- §1 amendment 2026-11-26 (#2614: issue-check judges the issue against the system) → `plugins/agent/intake/tests/intake-repo-check-test.sh` IC1–IC7, IC9–IC11 (IC8 gone with audit E, F21: no suggest type)

- §1 §2 amendment 2026-11-29 (#1608: a limit the issue no longer states can be removed; one it still states cannot; in the record form since 2026-12-06) → `tests/unit/intake-reply-form-test.sh`, `tests/unit/records-previous-work-test.sh` (#2678: intake's records are its list)

- §1 amendment 2026-11-24 (#2603: a do-not sorted; a wrong id answered with a corrected one), as amended 2026-12-05 (#2678: a limit's id is one of intake's RQ ids, one pool) → `tests/unit/limits-test.sh`, `tests/unit/record-file-test.sh` F1 (#2678: a limit is a record of intake's); `tests/unit/limits-test.sh` LM1–LM10, LM12 (limits under RQ ids; LM11 retired, #2679: no KEPT:/BROKEN: lines)

- §1 amendment 2026-11-20 (#2571: intake's questions) → `tests/unit/intake-unclear-test.sh` IU1 (the writing call is told the form and the rule), IU2 (a good question open in its records, no copy in its result — #2680), IU3 (no ASSUMED, or a quote not in the issue, asked again, saying so), IU4 (still bad: left out, noted, the run goes on), IU5 (the check is shown each carried question and the answer forms), IU6 (answered: closed in its records with its WHY, QUOTE and question — #2680: no copy in its result — not again in the notes), IU7 (open kept; not needed dropped and recorded), IU8 (no answer: asked again, naming it; still none: kept), IU9 (an answer's quote not in the issue: asked again), IU10 (an unchanged issue keeps them with no call), IU11 (a failed try keeps them), IU12 (a pass that writes no list keeps them)

- §1 §2 amendment 2026-11-20 (#2569: a missing requirement is the issue's own sentences; the last list is a starting point) → `tests/unit/intake-missing-quote-test.sh` M1 (a paraphrase is asked again once, saying so; the whole R6 then passes), M2 (R6 whole, marks dropped, passes first time), M3 (a part of a sentence is refused; one whole sentence passes), M4 (a paraphrase twice is kept and named in intake's result and summary, and the run goes on), M5 (the list's ids for the issue's item names), M6 (a limit is not held to it), M7 (the check is told what the issue's words are), M8 (a hard-wrapped sentence is one sentence), M9 (an item's sub-bullets are part of it), M10 (#1764's R6, hard-wrapped, passes first time), M11 (the words between ids are whole sentences of one item, in order), M12 (the issue is made ready once a call), M13 (the review's cases); `tests/unit/intake-reply-form-test.sh`, `tests/unit/records-previous-work-test.sh` (#2678: intake's records are its list)

- §1 amendment 2026-11-16 (#2555: an issue's terms travel word for word) → `tests/unit/issue-terms-test.sh` TM1 (copied word for word, no model), TM2 (none without a section), TM3 (a kept list gets them; the reader), TM4 (design's prompt), TM5 (the coverage check, and contradicts for a term used differently), TM6 (test-author's and issue-acceptance's prompts), TM7 (CRLF, a `#` line in a fence, `## Terms:`, `## TERMS`, a heading inside a fence)

- §1 amendment 2026-11-15 (#2550: a limit keeps its "Do not"; the lists; intake's numbers from its check's count) → `tests/unit/limits-test.sh` LM1–LM4, LM9, LM10, LM12; `tests/unit/ids-one-rule-test.sh` (was N1 — #2678: the records file gives every id — `tests/unit/record-file-test.sh` F1, F9), (was N5 — #2678: the records file gives every id — `tests/unit/record-file-test.sh` F1, F9); `tests/unit/intake-requirements-model-test.sh` I8 (#2678: ids-one-rule N1, N5 retired — the records file gives every id: record-file-test.sh F1, F9)

- Amendment 2026-11-09 (#2508) §4 → `tests/unit/design-names-no-files-test.sh` N1, N8 (no scope block is asked for or required), N9 (was N10 — #2678: no TESTFILES list; a question is a record in the form — `tests/unit/design-records-test.sh` DR2, `tests/unit/record-reply-test.sh` P4) (UNCLEAR lines); `tests/unit/issue-acceptance-records-test.sh` IAR6 (the change is held to the requirements; was issue-acceptance-unasked U1–U4)
- Amendment 2026-11-08 (#2495) §4 → `tests/unit/design-coverage-test.sh` (was NS1 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8) (the prompt asks for no scope verdict), (was NS2 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8) (a reply with no scope lines is complete, in one call), (was NS3 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8) (a scope line is no finding), (was X3 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8) (the scope is not shown to judge)

- Amendment 2026-11-07 §1 → `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id); §4 → `tests/unit/design-coverage-test.sh` I1 (the prompt carries the issue's own words, found among the inputs; with no issue it claims none)

- Amendment 2026-11-06 (#2482) §1 → `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id)

- §1 amendment 2026-11-06 (#2480: intake says which codes it held the one pool to) → replaced by #2482: the event is gone, enforced by `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id)

- §1 §2 amendment 2026-11-06 (#2477: the list is kept while nothing it is written from changed) → `tests/unit/intake-kept-list-test.sh` K1–K6
- §1 amendment 2026-11-06 (#2476: one pool, held by intake too — replaced by #2482's prefixes; a note about the work is not a requirement) → `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id); `tests/unit/record-file-test.sh` F1, F9, `tests/unit/ids-one-rule-test.sh` N4, N6 (#2678: the records file gives every id); `tests/unit/intake-process-notes-test.sh` P1–P4
- §1 §2 amendment 2026-11-03 (#2462: ids describe their requirement and never move; a removal says why) → `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id); `tests/unit/intake-requirements-model-test.sh` I1, I2; `tests/unit/intake-reply-form-test.sh`, `tests/unit/records-previous-work-test.sh` (#2678: intake's records are its list)
- §1 §2 amendment 2026-11-02 (#2460: intake starts from its last list and says what changed; one item per line) → `tests/unit/intake-reply-form-test.sh`, `tests/unit/records-previous-work-test.sh` (#2678: intake's records are its list); `tests/unit/reply-multiline-test.sh` Q1
- §1 amendment 2026-11-01 (#2448: intake's calls have no tools) → `tests/unit/intake-no-tools-test.sh` T4
- §1 amendment 2026-11-01 (#2445: a model writes and checks the list) → `tests/unit/intake-requirements-model-test.sh` I1–I7; `tests/unit/requirements-list-test.sh` Q1
- §4 amendment 2026-11-01 (#2445: the check looks both ways; [done] evidence shown — scope judging removed by #2495) → `tests/unit/design-coverage-test.sh` X1, (was X2 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8), X4, (was X5 — #2678: no scope block; what the design commits to outside the issue — `tests/unit/design-check-every-part-test.sh` E2, E3, `tests/unit/design-coverage-test.sh` X1, X4, `tests/unit/design-names-no-files-test.sh` N8)

- §1 → `tests/unit/requirements-list-test.sh` Q1 (sequential ids, assigned by the engine; words kept)
- §2 → `tests/unit/requirements-list-test.sh` Q1 (the manifests declare the output and the four inputs; a goal run leaves no list)
- §3 → `tests/unit/requirements-list-test.sh` Q2 (covers split from the text and evidence, either order), Q3 (an uncovered R fails, named with its words; all covered — one by `[done]` — passes; no list skips), Q4 (the design prompt shows the list and the covers syntax)
- §4 → `tests/unit/requirements-list-test.sh` Q5 (spec-coverage prompt), Q6 (issue-acceptance prompt)
- Amendment 2026-11-12 §1 (#2527: removed items shown with their words; no "name a listed id"; in the record form since 2026-12-06) → `tests/unit/intake-process-notes-test.sh` P5, P6 (an id not shown: "not in this message")
- Amendment 2026-11-12 §4 (#2527: an uncovered quote may be the issue's words) → `tests/unit/design-coverage-test.sh` I2
- Amendment 2026-12-05 (#2678) §2 (a pass with no list says so; a failed try keeps what the list was written from; an old requirements.json never read) → `tests/unit/requirements-list-test.sh` Q1, `tests/unit/intake-kept-list-test.sh` K8, K9
- Amendment 2026-12-05 (#2678: the list is intake's records) §1 → `tests/unit/intake-records-test.sh` (was IR1–IR5 — #2678: intake's records through its take — `tests/unit/intake-reply-form-test.sh` IR2, IR4, IR5, `tests/unit/record-file-test.sh` F1) (records under intake's ids, limits marked, removed with why, written once, read back), `tests/unit/requirements-list-test.sh` Q1 (intake's records output, no requirements.json, a goal run writes none), `tests/unit/intake-records-test.sh` (was IR7 — #2678: intake's records through its take — `tests/unit/intake-reply-form-test.sh` IR2, IR4, IR5, `tests/unit/record-file-test.sh` F1) (a removed id written once; an unreadable list no write), IR8 (a removed one shown to no stage), IR9 (a write that fails ends intake broken); §1 result → `tests/unit/intake-kept-list-test.sh` K5 (input_fp), K7 (a kept list's result carries the terms and issue ids), `tests/unit/issue-terms-test.sh` TM3 (terms), `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id); §2 → `tests/unit/intake-records-test.sh` (was IR6 — #2678: intake's records through its take — `tests/unit/intake-reply-form-test.sh` IR2, IR4, IR5, `tests/unit/record-file-test.sh` F1), `tests/unit/issue-acceptance-records-test.sh` IAR9 (a changed requirement judged again; was issue-acceptance-per-item PI13); §3 §4 → `tests/unit/requirements-list-test.sh` Q3–Q6
- Amendment 2026-12-06 (#2678: numbered parts, no comments, the check in the record form, questions as findings) → `tests/unit/intake-texts-test.sh` IT1–IT5 (parts; the body, never a comment; numbered; issue-text records; sources and judging again); `tests/unit/intake-reply-form-test.sh` (#2678: intake's check in the record form); `tests/unit/intake-kept-list-test.sh` K6 (a new comment makes no call), K10 (a try that wrote its list and then failed carries no fingerprint); `tests/unit/intake-texts-test.sh` IT7 (a body past the argument limit is written); `plugins/agent/intake/tests/intake-test.sh` [#1729] (no comment reaches the goal); `tests/unit/intake-reply-form-test.sh`, `tests/unit/records-previous-work-test.sh` (#2678: intake's records are its list); `tests/unit/intake-unclear-test.sh` IU2, IU5–IU9 (questions in the records, closed by the check); `tests/unit/intake-missing-quote-test.sh` M1–M6, M10, M12 (a new requirement in the issue's words); `tests/unit/intake-process-notes-test.sh` P2–P6; `tests/unit/limits-test.sh` LM1, LM3, LM9; `tests/unit/record-file-test.sh` F1, F9, `tests/unit/intake-reply-form-test.sh` (#2678: the records file gives every id)
- Amendment 2026-12-07 (#2678, §1) → `tests/unit/record-file-test.sh` F1, F9; `tests/unit/ids-one-rule-test.sh` N4
- Amendment 2026-12-14 (audit D2/D3: hydrate reads the issue; intake takes it in) → `tests/unit/hydrate-issue-texts-test.sh` H1–H3 (parts, no comment, an edit supersedes); `tests/unit/intake-reads-hydrate-texts-test.sh` I1–I3 (no GitHub call; sources name hydrate's parts; holds; an edit judged again); `tests/unit/intake-texts-test.sh`
- Amendment 2026-12-16 (#2681, §1: no UNCLEAR line is written or read) → `tests/unit/old-forms-gone-test.sh` OG6 (no UNCLEAR line asked for or read; an old-form line is no question)
