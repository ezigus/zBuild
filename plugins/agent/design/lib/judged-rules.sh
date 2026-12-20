#!/usr/bin/env bash
# plugins/agent/design/lib/judged-rules.sh — the rules design's check judges a
# design by, written once (#2668, ADR-069 §3). The check's prompt
# (coverage-prompt.sh) prints them where it always did; design's own prompt
# (run.sh) is given the same words, so the writer knows what it is judged by.
# Each is read from a heredoc, which the plain-prompts lint reads. No fork.
#
# Sourced library: no set -euo pipefail.

[[ -n "${_ZBUILD_DESIGN_JUDGED_RULES_LOADED:-}" ]] && return 0
_ZBUILD_DESIGN_JUDGED_RULES_LOADED=1

IFS= read -r -d '' _DJR_PARTS <<'EOF' || true
Judge every part of the design — each SPEC line, the steps and the decisions — against everything the issue gives you: its REQUIREMENTS, its LIMITS, its TERMS and its own words.
Every part must be needed by them and agree with them. A part carried over from an earlier design is judged the same as a new one.
Find EVERY part that commits to something that the issue does not ask for, or that contradicts it — not only the first.
Every SPEC shown in full is such a part, line by line.
EOF

IFS= read -r -d '' _DJR_STATUS <<'EOF' || true
Check each SPEC's status against the code from before this change and the
issue. Its status follows from three facts:
- Is it a change to a document only? Then it is [doc].
- If not, does the code from before this change already behave as the SPEC says — by any route, a fallback included? If not, it is [code].
- If it does, is work still needed that changes no behaviour — a test, a config, a refactor? Then it is [no-code]; if none, it is [done].
When a SPEC is a test the issue asks for, judge the behaviour that test proves: when the code already behaves so, no test of it existing yet does not make it [code].
EOF

# What each status carries, and a removal's form (#2802): the check that asks for
# a status says what it carries, so the writer never keeps parts a [doc] has none of.
IFS= read -r -d '' _DJR_CARRIES <<'EOF' || true
What each status carries:
- Every SPEC but a [doc] one says, in its words and in its parts, what someone could see happen, never what a file contains.
- [code] and [done]: Given/When/Then.
- [no-code]: Given/When/Then only if it has them.
- [doc]: no Given/When/Then and no test: in its own words, what the doc must tell a reader. A SPEC that becomes [doc] drops its parts.
A SPEC that removes something says, in its words and in its parts, what happens when someone uses the removed thing, never that a file no longer exists. Its words: running scripts/old.sh finds no such script. Its parts: When: someone runs scripts/old.sh; Then: there is no such script to run.
EOF

IFS= read -r -d '' _DJR_SEVERAL <<'EOF' || true
Several SPECs may cover one requirement together, one thing each: judge every
SPEC that names it, together.
EOF

IFS= read -r -d '' _DJR_COVER <<'EOF' || true
Mapping is not enough: those SPECs together must demand ALL of the requirement.
A set of SPECs that demands less than the requirement — a subset of the cases,
a weaker condition, some of the files, a narrower scope — leaves it uncovered. Name the
requirement as uncovered and say what the SPECs leave out.
EOF

# A refused SPEC line is named by one of these problems (the check's answer form
# keeps the status problem, which carries its own form, next to them).
IFS= read -r -d '' _DJR_LINES_A <<'EOF' || true
- not-asked — the line commits to something the issue does not ask for, or contradicts it
- untestable — only for a Then, or an And under a Then: it must be something a
  test can observe after the When — an output, a result, a file the code
  writes, an event — never what a file or a test contains, and never "it works"
- how — the line says how the code is built, or how a test sets something up or
  checks it; a Given names the situation the code is in, never the steps a test
  takes to get there
EOF

IFS= read -r -d '' _DJR_LINES_B <<'EOF' || true
- contradicts — the line cannot be true together with something else, and WHY
  says what and where
- duplicate — only for the When: another SPEC already has this action, and WHY
  names it
- new-owner — only on Title: the SPEC builds something new for a job that
  something in the code from before this change already does; the QUOTE is a
  line of that existing owner, as <file> | <one line of it>
- test — a step whose work is writing or changing a test: a test is not a design part.
- unhandled — a decision that relies on an outside thing it does not say how it handles.
EOF

IFS= read -r -d '' _DJR_HEAD <<'EOF' || true
### HOW YOUR DESIGN IS JUDGED — a check reads your design and refuses every part that breaks one of these rules. They are the check's own words; it names a refused line by its problem.
EOF

IFS= read -r -d '' _DJR_RECHECK <<'EOF' || true
Before you answer, check every part of the design against these rules — the parts you kept as well as the parts you changed, not only the parts a finding names. A fix that breaks another rule is refused on the next try.
EOF

# Each value without the heredoc's last newline: the prompts place their own.
_DJR_PARTS="${_DJR_PARTS%$'\n'}" _DJR_STATUS="${_DJR_STATUS%$'\n'}" _DJR_CARRIES="${_DJR_CARRIES%$'\n'}" _DJR_SEVERAL="${_DJR_SEVERAL%$'\n'}"
_DJR_COVER="${_DJR_COVER%$'\n'}" _DJR_LINES_A="${_DJR_LINES_A%$'\n'}" _DJR_LINES_B="${_DJR_LINES_B%$'\n'}"
_DJR_RECHECK="${_DJR_RECHECK%$'\n'}" _DJR_HEAD="${_DJR_HEAD%$'\n'}"

# _design_judged_rules_v <var> — design's own section: the rules in the check's
# words, then the instruction to check the whole design against them. A ###
# heading: a part of What you own, never a section of the prompt's own.
_design_judged_rules_v() {
    local -n _djr_out="$1"
    _djr_out="${_DJR_HEAD}

${_DJR_PARTS}

${_DJR_STATUS}

${_DJR_CARRIES}

${_DJR_SEVERAL}

${_DJR_COVER}

${_DJR_LINES_A}
${_DJR_LINES_B}

${_DJR_RECHECK}"
}
