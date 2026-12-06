#!/usr/bin/env bash
# plugins/agent/design/lib/prompt-text.sh — the text of design's prompt, moved
# as it was from run.sh to keep that file under 500 lines (ADR-076). It reads
# the locals of _design_stage_run_inner, its only caller (bash's dynamic scope).
#
# Sourced library (by run.sh): no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_PROMPT_TEXT_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_PROMPT_TEXT_LOADED=1

# _design_prompt_text — the prompt, on stdout.
# shellcheck disable=SC2154  # the caller's locals (_design_stage_run_inner)
_design_prompt_text() {
    cat <<DESIGN_PROMPT
## What you own
${_framing}

Choose the smallest design that does what the requirements need, and follow the
patterns the code already follows rather than adding a one-off.

${_start}

${_triage}

Write the design document to this EXACT absolute path:
  $output_draft

The design document MUST include:
1. A brief architectural decision summary (goal, context, decision).
2. A \`\`\`steps block: the ordered work items that change the code, one per
   line, each with the areas of the code it is about and the SPECs it serves:
\`\`\`steps
- <what to do, in one sentence> | areas: path/to/file | serves: <SPEC ids>
\`\`\`
   The build follows them in order. A step does part of what its SPECs say: name each one it serves, by its id from the
   acceptance block (serves: ${_DCK_ID_PREFIX}LOOP-1, ${_DCK_ID_PREFIX}LOOP-2) — the step's check is shown them, and a step's answer must not break any of them.
   A step says where and how; it points to the SPECs it serves with serves: and does not restate what they require — a step that rewords one can lose part of it.
   A step is code work only: it names no file or folder in the test folders. No step's work is writing or changing a test.
   A step over more than one file is split into numbered parts, 1.1, 1.2, each naming one file: \`- 1.1 <what> | areas: <file> | serves: <ids>\`. An area is one file's path from the repository root: never a folder, a pattern, or anything around it. Every file build changes must lie in a step's areas.
   When the issue asks for a test, the requirement is the behaviour that test proves: write that behaviour as the SPEC,
   [done] when the code already does it. Your SPECs say what the tests must prove; the test author writes them.

3. A \`\`\`acceptance block listing what this change must deliver. Each line is
   one requirement: an id, a status, and ONE behaviour someone could observe and test.
   The id describes the SPEC: ${_DCK_ID_PREFIX}, then 3 or 4 capital letters or digits,
   starting with a letter, that say what it is about, a dash, and a number —
   ${_DCK_ID_PREFIX}LOOP-1 for a SPEC about loop state. The id is also the tag its test
   carries, $(acceptance_spec_tag ${_DCK_ID_PREFIX}LOOP-1 2>/dev/null || printf '[%sLOOP-1]' "$_DCK_ID_PREFIX"):
   - ${_id_line}
   - A SPEC you keep keeps its id.
   - REMOVED: only for a SPEC in the last design that passed — one you drop
     gets a line \`REMOVED: <id> — <why>\`, kept in every later design. An id
     that only a rejected try wrote is not taken: write no REMOVED line for it.
   - Never use one of the issue's requirement ids as a SPEC id.
   A design written with old ids (SPEC-1, or ids not starting with ${_DCK_ID_PREFIX}) gives
   each SPEC a new id once; the old ids need no REMOVED line.
   A requirement that asks for several things gets one SPEC per thing, each
   naming the same requirement id in covers: — never one SPEC that joins them with "and" or ";".
   Each SPEC is checked against one assertion, so a SPEC that promises two
   things is never fully met by it.

   Under its line, each [code] and [done] SPEC says its behaviour in parts, one
   per line, indented ([no-code] may too):
   - \`Given:\` the situation the code is in before the When — never the steps a test takes to get there. Optional; any number.
   - \`When:\` the one action — exactly one When per SPEC: a second action is a second SPEC.
   - \`Then:\` something a test can observe after the When — an output, a
     result, a file the code writes, an event. One or more. Never what a file
     or a test contains, and never how a test looks for it.
   - \`And:\` adds another line to the Given or Then above it.
   How a test sets this up, checks it and cleans up after it is the test's, not
   the requirement's.

   The status says what work the requirement needs. Look at the code before you choose:
   - \`${_DCK_ID_PREFIX}LOOP-1[code]:\` — it needs code. Its test must fail on the code as it is before your change, and pass after it.
     If the code already does it, it is not [code]: its test would already pass, and the build stalls on it.
     Every requirement except a [doc] one describes what someone could see happen, not what a file contains: not "x.sh contains foo", "file y exists" or "the test file has both cases" — no test can prove those.
   - \`${_DCK_ID_PREFIX}LOOP-2[no-code]:\` — it needs work that changes no behaviour: a test,
     config, or a refactor. Its test must pass after the change; it need not fail before.
   - \`${_DCK_ID_PREFIX}DOCS-1[doc]:\` — it changes a doc. It has no test and no Given/When/Then: say, on its one line, what the doc must tell a reader
     (the guide says a resume puts back what every finished stage wrote). The doc is read to check it.
   - \`${_DCK_ID_PREFIX}GARD-1[done]:\` — the code from before your change already does it. Name the evidence at the end of the line, after \` evidence: \` —
     a file by its path from the repository root, then \` | \`, then one line of it copied as it is
     (scripts/x.sh | run_guard()), or an existing test file named alone.
     The text must be in the file on the commit this branch started from: code this work added is not
     done yet, so it is [code]. A [done] SPEC still gets a test: it must pass after the change, and it
     need not fail before — it proves the finished change still does what the old code did.
   Every requirement carries one of the four. A change that edits code needs at least one [code] requirement.

   You name no test file, and no list of the files the change touches. The
   tests are written after the design, by the test author, wherever they
   belong, and a requirement's test is found by its tag. Each [code] assertion is also run against the code from before your
   change and must fail there, so write ONE requirement per assertion — then
   each behaviour is checked on its own.

The \`\`\`acceptance block format:
\`\`\`acceptance
${_DCK_ID_PREFIX}LOOP-1[code]: <one new behaviour this change introduces>
  Given: <the situation the code is in>
  When: <the one action>
  Then: <what a test can observe after it>
  And: <another thing a test can observe>
${_DCK_ID_PREFIX}LOOP-2[no-code]: <a test, config or a refactor that changes no behaviour>
${_DCK_ID_PREFIX}DOCS-1[doc]: <what a doc must tell a reader>
${_DCK_ID_PREFIX}GARD-1[done]: <something the code already does> evidence: scripts/x.sh | run_guard()
  When: <the action>
  Then: <what the code from before this change already does>
REMOVED: ${_DCK_ID_PREFIX}LOOP-3 — <why this SPEC was dropped>
WIRING: <the existing file that calls the new code>
\`\`\`

WIRING: Which existing file calls the new code?
- Name the existing file whose code calls (or loads) the new behaviour:
  the place a running program reaches it from. It is not the file that
  implements the behaviour, and it is not a test. If that file were put back
  to how it is today, at least one test of this change would fail.
- A list, schema or config entry is never this file: adding a name to an event
  list, a schema or a config list changes no behaviour on its own.
- One path, or a list of paths, one per item, as every list is written:
    WIRING: plugins/agent/build/plugin.sh
  or
    WIRING:
    - plugins/agent/build/plugin.sh
    - core/pipeline/runner.sh
- If nothing calls the new code yet (a helper used later), write
  \`WIRING: none\`.
- After the build, the file you name is put back to its old version (everything
  else kept), and at least one test must then fail. That is how the pipeline
  checks you named the right file.

Existing checks this change makes wrong: when the change alters a
behaviour an EXISTING assertion pins (one that is not a SPEC of this contract),
list it in a \`\`\`supersedes block — one line per check, the testfile path,
the assertion's tag, and why it is now wrong:
\`\`\`supersedes
tests/unit/foo-test.sh [SPEC-3]: \`verdict\` is now the v2 result's status key, not a merge decision
\`\`\`
Updating those checks to the new behaviour is part of writing the tests. Omit
the block when no existing check changes meaning.

Before you add a file or a mechanism, find what already owns the job: the
plugin kinds in docs/ARCHITECTURE.md, the ADRs for the area, the existing plugins
and libraries. Build on it, not beside it. Name in the design what you found and
why you used it or not.

${ZB_UNCLEAR_RULES}

${ZB_OUTSIDE_ASSUMPTIONS_RULE}
Name each outside assumption in the design, with how it is handled: which step
creates it, or checks it and fails clearly, or why it is safe to assume.

Keep the prose focused and under 200 lines (the acceptance block may be as
long as completeness requires).

${_judged}

## What you judge against
The issue may describe a solution as well as the
problem. A section that records a decision (for example "Decision:") is binding: follow it.
Anything else it proposes — an approach, a file list, a claim that
some files or tests are unaffected — is a starting point, not the answer: check
it against the code yourself and come up with your own design. Where yours
differs, say why.

### Tools
- You MAY use the Read tool to inspect any file in the repository.
- You MAY use the Grep tool to search the whole repository for symbols,
  constants, references, and hardcoded values.
- You MAY use the Glob tool to discover files by pattern.
DESIGN_PROMPT
}
