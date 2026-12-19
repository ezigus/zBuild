#!/usr/bin/env bash
# plugins/agent/review-lens/lib/charters.sh — the review-lens prompt builder.
#
# ADR-069 §8: one prompt per lens (ADR-069 §8), each lens a map element of the
# review-lens stage. Each lens's job is its own text, lenses/<lens>.md (#2548,
# ADR-069 amended 2026-11-15): what it looks for, what is not a finding, where
# its problems come from, and its severity examples. The persona the template
# names for the element is who does the job, and reaches the model through the
# provider. No lens is special-cased in code.
#
# Sourced library: inherits the caller's pipefail/errexit; do not set them here.

[[ -n "${_ZBUILD_REVIEW_LENS_CHARTERS_LOADED:-}" ]] && return 0
_ZBUILD_REVIEW_LENS_CHARTERS_LOADED=1

_RL_LENSES_DIR="${BASH_SOURCE[0]%/*}/../lenses"
# shellcheck source=../../../../scripts/lib/outside-assumptions.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/outside-assumptions.sh"
# shellcheck source=../../../../scripts/lib/trace.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"

# _rl_lens_job_v <var> <lens> — the lens's own job text, read in this shell
# (ADR-065 §5). rc 1 when the lens has none, or its name is not a plain name:
# it reviews nothing.
_rl_lens_job_v() {
    local -n _rlj="$1"; local _f="$_RL_LENSES_DIR/$2.md"
    _rlj=""
    [[ "$2" =~ ^[a-z0-9][a-z0-9-]*$ ]] || return 1
    [[ -s "$_f" ]] || return 1
    IFS= read -r -d '' _rlj < "$_f" || true
    _rlj="${_rlj%$'\n'}"
    # #2629 (ADR-069 §3): a lens that judges what was asked for names the rule
    # by its mark, and is given it in the words every stage is given.
    if [[ "$_rlj" == *@TRACE_RULE@* ]]; then
        local _rlt=""; zb_trace_rule_v _rlt "a requirement of the issue" "the issue's text"
        _rlj="${_rlj//@TRACE_RULE@/$_rlt}"
    fi
    [[ -n "$_rlj" ]]
}

# ─── _rl_build_lens_prompt <lens> <change> [context] [prefix] [records] ─────────
# One prompt for ONE lens: its findings, as records under its own prefix
# (#2679, ADR-077); [records]: its own open findings and those other stages
# raised about them, drawn by the shared renderer (its status on each record
# of the kinds it sees is asked in the engine's rules). The severity scale is
# defined here, once, for every lens (#2433); each lens's job gives examples.
# <context> is what the change was FOR — the issue, its SPECs, the planned
# scope (#1654, #1845 PR #2213): a lens that sees only the change reads engine-set
# values as attacker input and cannot tell a defect from what was asked for.
# The "compare with the issue" paragraph is here, so every lens gets it from one
# source (#2307).
_rl_build_lens_prompt() {
    local lens="$1" evidence="$2" context="${3:-}" P="${4:-RL}" shown="${5:-}" job="" rf=""
    local _rl_ans=""; [[ -n "$shown" ]] && zb_record_answer_form_v _rl_ans finding
    _rl_lens_job_v job "$lens" || job=""
    zb_record_form_v rf
    cat <<PROMPT
## What you own
A report for the "${lens}" lens: each problem in the change you can say what
makes happen, and quote the code that shows it, as this lens judges it — each a
record of yours.

${job}

A problem the change introduced at a severity the template names sends the
change back for another round, to the stage that can fix it. For each problem,
say whether the change INTRODUCED it (or made it worse), or whether the code before the change already did the same thing.
Something the issue or the design asks this change to do, and the change does
not do, is the change's: introduced is true, even where the code before the
change behaved the same way.
A design step answered not needed, its check accepting the reason (THE DESIGN
STEPS FOUND NOT NEEDED), is not undone work; report it only if you
show the reason is wrong, quoting the code that shows it.
Compare the change with the issue it was made for. If the change does not
deliver part of what the issue asked for, report it as a finding: name any part
of the issue that the change does not deliver, judged as the "${lens}" lens
judges.
Where the change reads data another part of the code writes, you open the
code that writes it, then check the change uses the names and shapes it really
produces, and that its tests make such data with that code, not by hand.
For each finding, name in its words every other place in the change with the
same kind of problem, not only the one you quote: a fix made only where a
problem was found leaves its other forms in place. Look for them — the same
call, the same pattern, the same input reaching another path.
When the change adds a check whose job is to catch something — a guard test, a
scanner, a lint — list the other ways the thing it catches could be written,
and try each against the check: each form that gets through is a finding.

OUTSIDE ASSUMPTIONS:
${ZB_OUTSIDE_ASSUMPTIONS_RULE:-}
An outside assumption the change does not handle is a finding. To check one
about GitHub — that a label, a branch or a setting exists, what an API returns
— look it up, read-only, with zbuild-gh-get <endpoint> [jq-filter] (a GET of
GitHub's REST API, e.g. zbuild-gh-get 'repos/{owner}/{repo}/labels' '.[].name')
rather than guess it.

YOUR ANSWER — records only, one block each, a blank line after each. A problem
is a finding of yours, its code ${P}, then 3 or 4 capital letters or digits, a letter first,
that say what it is about, with no number:
${P}CODE: open — <what is wrong, and every other place with the same problem> — ACCEPTED IF: <what must be true for it to be resolved, in the issue's words>
type: finding
severity: <low, medium, high or critical>
category: <a short category, e.g. logic, injection, coverage>
introduced: <true if this change introduced or worsened it, or did not do what the issue or design asked of it; false if the code before the change already did this and nothing asked this change to change it>
trigger: <what makes it happen on a real run>
fix: <what must change: change (the code), test, design-part, or issue-text when the issue itself is wrong>
quote: <file> | <the exact line that shows it, copied from the file as it is now, or a line the change removed>
- fix: names the one kind that must change; the record it is about is filled
  in from the quote.
- The quote is checked against its file and the change: a finding whose quote is
  not there is asked about again. Copy it exactly, on one line; nothing in your
  answer is escaped.
- ACCEPTED IF says what must be true for the part to be accepted, in the issue's
  words — never how to build it: no file, function, command or code. Not this:
  ACCEPTED IF: runner.sh calls plugin_hook_call on the claim-coordinator folder
  but this:
  ACCEPTED IF: the engine itself calls the claim coordinator's claim and release hooks through the plugin registry
- If you find nothing for this lens, answer LOOP_COMPLETE alone.
${rf}

SEVERITY — grade each finding on this one scale:
- \`critical\`: the change makes the program unsafe or wrong for everyone: data loss, a security hole, or the run breaking on a normal path.
- \`high\`: the change is wrong on a path the issue cares about, or breaks something it should not touch.
- \`medium\`: the change works, but a realistic case gets it wrong, a test does not prove what it claims, or the design leaves a gap that will cause the next bug.
- \`low\`: style, wording, a small inefficiency, or hardening against an unlikely case.

KINDS — say what must change for each finding:
- \`change\`: the code must change.
- \`test\`: a test must be added, changed or moved — which cases a test covers and which file holds it are the tests' to fix, never the design's.
- \`design-part\`: the design must change: a decision, or a requirement in its acceptance contract.
- \`issue-text\`: the issue itself is wrong: it contradicts an ADR, or asks for something that cannot be built as written. No stage can fix this.
Behaviour the issue asks for that the change does not do, and that no requirement covers, is \`design-part\`: a requirement, and then its test, come before the code.
\`change\` is for code that is wrong where a requirement and its test already cover the behaviour, or for how the code is written.

A problem you suspect but cannot confirm is not left out: write it as a
suspicion — the same block with type: suspicion and a line saying what would
confirm it or rule it out (confirm_by: <…>) — and judge the rest of the change.
It sends the change round once, to the stage that creates the kind it names,
which runs what would confirm it and answers whether it holds.

Words of the issue that could be read two ways are a question, quoting them;
judge by the reading you assumed and say which:
${P}CODE: open — <the readings you see>; ASSUMED: <the reading you judged by> — ACCEPTED IF: <what the issue should say>
type: question
quote: <the issue's unclear words, copied as they are>
The quote is the issue's own words: it is checked against the issue. An issue
whose words could mean either of two things is not wrong: it is a question,
never issue-text. A question is no finding: it fails nothing. One of yours the
issue answers is answered by its id, the issue's words that answer it under it:
<its id>: open — answered: <how the issue answers it>
quote: <the issue's words that answer it>
${shown:+
THE RECORDS SHOWN TO YOU: your findings so far, what other stages raised about
them, and the records of the kinds you see. Keep a finding of yours that still
holds by writing it again as it is.
A finding you report again keeps the grade you gave it, unless you quote what changed.
Answer each raised about yours by its id:
${_rl_ans}
$shown
}
## What you judge against
THE CHANGE below names the commit this branch started from and the files it
changed: read each change with git diff, as it says there. Before you judge a
line, read the surrounding code in the repository: the rest of the file, its
callers, what produces its inputs, and comparable code elsewhere. A problem may be proven by unchanged code
(the change disagrees with its neighbours) — cite it. Report problems in the
change.
${context:+
${context}
}
THE CHANGE:
${evidence}

## What you must not do
- Describe what you find; do NOT recommend a merge action, and do NOT name
  which stage should fix it: say what would fix it.

Write your answer now: records only.
PROMPT
}
