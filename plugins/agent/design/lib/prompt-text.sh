#!/usr/bin/env bash
# plugins/agent/design/lib/prompt-text.sh — the text of design's writing call:
# the plan written as its records, in the one record reply form (#2678,
# ADR-067 §5). It reads the locals of _design_prompt_whole (_start, _triage,
# _judged) and _design_stage_run_inner (reply_copy), via dynamic scope.
#
# Sourced library (by run.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_PROMPT_TEXT_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_PROMPT_TEXT_LOADED=1

# _design_prompt_text — the prompt, on stdout.
# shellcheck disable=SC2154  # the callers' locals (_design_prompt_whole, _design_stage_run_inner)
_design_prompt_text() {
    local _px="${_DCK_ID_PREFIX:-DS}" _q="" _rf="" _dans=""; zb_record_form_v _rf
    zb_record_answer_form_v _dans design-part; _dans="  ${_dans//$'\n'/$'\n'  }"
    zb_question_record_rules_v _q "$_px" design
    # Read into a variable and printed: no cat to start (ADR-065).
    local _dpt; IFS= read -r -d '' _dpt <<DESIGN_PROMPT || true
## What you own
Your job: write the plan — the change's decisions, its acceptance contract
and its work steps — as your records. Your reply is your records, in the form
below; write it to this EXACT absolute path as you go, and give it as your
answer when you finish. What the file holds when your time runs out still
counts:
  ${reply_copy}

Choose the smallest plan that does what the requirements need, and follow the
patterns the code already follows rather than adding a one-off.

${_start}

${_triage}

## How you write your records
Each part of the plan is one record, one block, a blank line after each:

${_px}CODE: proposed — <its words>
type: <spec, step, wiring, supersedes, decision or title>
<its fields, one a line: field: value>

The title's code is ${_px}TITL, every decision's ${_px}DECI, every step's ${_px}STEP, the wiring's ${_px}WIRE and every check it supersedes ${_px}SUPR:
write that code, the same for each of its type.
A SPEC or a question names its own code: ${_px}, then 3 or 4 capital letters or
digits, starting with a letter, that say what it is about. Records about the
same thing share the code.
${_rf}

A record you already have (shown under YOUR PLAN) you change with its id: new
words, or a field given again, which replaces it:
  <its id>: proposed — <its new words>
  parts: Given: …
Move one you drop to removed, saying why: <its id>: removed — <why>. Leave
one that still holds as it is: write nothing for it. A removed id is never used
again.

### The decisions and the title
One record of type title for the plan's title, and one of type decision for
each decision: the goal, the context, what you decided and why. Before you add
a file or a mechanism, find what already owns the job: the plugin kinds in
docs/ARCHITECTURE.md, the ADRs for the area, the existing plugins and
libraries. Add to it, not beside it, and say in a decision what you found and
why you used it or not.

### The SPECs: what this change must deliver
One record of type spec for each behaviour someone could observe and test:

${_px}LOOP: proposed — <one behaviour this change introduces>
type: spec
tag: code
requirements: <the ids of the requirements it covers, comma separated>
parts: Given: <the situation the code is in>
parts: When: <the one action>
parts: Then: <what a test can observe after it>
parts: And: <another thing a test can observe>

Its test carries the tag $(acceptance_spec_tag "${_px}LOOP-1" 2>/dev/null || printf '[%sLOOP-1]' "$_px") for it.
A requirement that asks for several things gets one SPEC per thing, each naming
the same requirement — never one SPEC that joins them with "and" or ";". Each
SPEC is checked against one assertion.

Its parts, one parts: line each, in order:
- Given: the situation the code is in before the When — never the steps a test
  takes to get there. Optional; any number.
- When: the one action — exactly one When per SPEC: a second action is a second SPEC.
- Then: something a test can observe after the When — an output, a result, a
  file the code writes, an event. One or more. Never what a file or a test
  contains, and never how a test looks for it.
- And: adds another line to the Given or Then above it.
How a test sets this up, checks it and cleans up after it is the test's.

Its tag says what work it needs. Look at the code before you choose:
- code — it needs code. Its test must fail on the code as it is before your
  change, and pass after it. If the code already does it, it is not code. No
  test can prove "x.sh contains foo".
- no-code — work that changes no behaviour: a test, config, or a refactor. Its
  test must pass after the change; it need not fail before.
- doc — it changes a doc.
- done — the code from before your change already does it. Name the evidence:
  evidence: <a file by its path from the repository root> | <one line of it, copied as it is>
  or an existing test file named alone. The text must be in the file on the
  commit this branch started from. A done SPEC still gets a test: it proves the
  finished change still does what the old code did.
A change that edits code needs at least one code SPEC. You name no test file:
a SPEC's test is found by its tag.

### The steps: the ordered work that changes the code
One record of type step for each piece of work, in the order the work follows them:

${_px}STEP: proposed — <what to do, in one sentence>
type: step
areas: <the one file it changes, by its path from the repository root>
serves: <the SPECs it does part of: one already in your plan by its id (DSLOOP-1); one you make in this reply by its code (DSLOOP), since its number is added after>
work: <one piece of code it adds or changes> — serves <the SPECs that piece serves>
work: <the next piece, a line each>

A step says where and how; it points to the SPECs it serves and does not
restate what they require. A piece that no SPEC it names needs does not belong
in the plan: leave it out, or raise a finding asking whether it is wanted. An area is one file's path from the repository
root: never a folder, a pattern, or anything around it. A step is code work
only: it names no file in the test folders. No step's work is writing or
changing a test: a test is not a design part. A step over more than one file is split into steps, one file
each. Every file the change edits must lie in a step's areas. When the issue asks
for a test, the requirement is the behaviour that test proves: write that
behaviour as the SPEC (done when the code already does it).

### The wiring: which existing file calls the new code?
One record of type wiring:

${_px}WIRE: proposed — <where the new code joins the system>
type: wiring
files: <the existing files whose code calls the new behaviour, comma separated>

The place a running program reaches the new code from — not the file that
implements it, and not a test; a list, schema or config entry is never it. If
that file were put back to how it is today, at least one test of this change
would fail. If
nothing calls the new code yet, files: none.

### Checks this change makes wrong
When the change alters a behaviour an existing assertion pins (one that is no
SPEC of yours), one record of type supersedes for each:

${_px}SUPR: proposed — <why the check is now wrong>
type: supersedes
path: <the test file>
tag: <the assertion's tag>

Updating those checks is part of writing the tests.

### Questions about the issue
${_q}

${ZB_OUTSIDE_ASSUMPTIONS_RULE}
Name each outside assumption in a decision, with how it is handled: which step
creates it, or checks it and fails clearly, or why it is safe to assume.

### Findings for you
A finding about your records that you did not raise is
shown under FINDINGS FOR YOU: answer each, with its id, after you change what
it needs:
${_dans}
A finding of your own checks is shown under YOUR PLAN, with your answer to
it when you gave one.

${_judged}

## What you judge against
The issue may describe a solution as well as the problem. A section that
records a decision (for example "Decision:") is binding: follow it. Anything
else it proposes — an approach, a file list, a claim that some files or tests
are unaffected — is a starting point, not the answer: check it against the code
yourself and come up with your own plan. Where yours differs, say why.

### Tools
- You MAY use the Read tool to inspect any file in the repository.
- You MAY use the Grep tool to search the whole repository for symbols,
  constants, references, and hardcoded values.
- You MAY use the Glob tool to discover files by pattern.
DESIGN_PROMPT
    printf '%s' "$_dpt"
}

# _design_prompt_whole — the whole prompt, on stdout: the start line for a first
# try or a later one, the text, and every part the call is given.
# shellcheck disable=SC2154  # the caller's locals (_design_stage_run_inner)
_design_prompt_whole() {
    local _start _judged _triage _data=""
    if zb_output_holds_work "$rec"; then
        _start="Your plan so far is shown under YOUR PLAN, with the findings of your own checks. Refine it: check every part against the code as it is now and the issue's requirements as they are now, change what no longer holds, and fix what each finding names. Keep what still holds; do not start over. If a finding says a code SPEC's test already passes on the code from before this change, rewrite that SPEC so its test fails on the old code and passes after — or, if the code already does it, make it a done SPEC and name its evidence (evidence: <a file> | <one of its lines>, or an existing test file). The evidence is checked."
    else
        _start="There is no plan yet. Write a first version early, saving it to the file above as you go, then improve it."
    fi
    _design_judged_rules_v _judged  # #2668 (ADR-069 §3): the check's rules, in its words
    _triage="A finding is yours only if changing the plan would fix it. Leave the others — a bug in the code, a test that does not run, a lint failure — and do not investigate them; answer each: not-mine, saying which kind must change: name it on a fix: line, except under a finding of yours, which has no fix: line: there, name it in your answer's words."
    [[ -n "$_base_dir" ]] && _data+=$'\n'"### The code from before this change"$'\n'"The commit this branch started from is a copy at $_base_dir. A done SPEC is checked there: to see whether the code from before your change already does something, open the file there, not in the working copy."$'\n'
    _data+=$'\n'"### The issue, in its own words"$'\n'"Its text records are under Records."$'\n'
    _data+=$'\n'"### Terms from the issue — each means this, and only this"$'\n'"The words its Terms section defines, in its text under Records."$'\n'
    [[ -n "$reqv" ]] && _data+=$'\n'"### Requirements from the issue"$'\n'"They are the requirement records under Records."$'\n\n'"Every requirement must be covered by at least one SPEC (its requirements: names it). A requirement the code already meets is covered by a done SPEC with evidence."$'\n'
    [[ -n "$_lims" ]] && _data+=$'\n'"### Limits from the issue — what this change must not do"$'\n'"They are the requirement records marked limit, under Records."$'\n\n'"Write no SPEC for a limit, and no step that does what one forbids."$'\n'
    [[ -n "$view" ]] && _data+=$'\n'"### YOUR PLAN, AND FINDINGS FOR YOU"$'\n'"Your plan's records and the findings for you are under Records."$'\n'
    _design_prompt_text
    printf '%s\n\n## What you must not do\n- Do not write any file other than the file above and your notes file.\n  Do not change the code: the plan says what changes, it does not make the\n  change.' "$_data"
}
