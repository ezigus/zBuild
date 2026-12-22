#!/usr/bin/env bash
# plugins/agent/build/lib/prompt.sh — prompt composition helpers for the build stage.
# Sourced by plugin.sh after shared libs (prompt-overrides.sh, etc.) are loaded.

[[ -n "${_ZBUILD_BUILD_PROMPT_LOADED:-}" ]] && return 0

# _bp_spec_tag <spec_id> — the tag an assertion carries for a SPEC
# (acceptance_spec_tag: [#<issue>/SPEC-n] under an issue). The bare form only if
# the library is somehow not loaded, so the prompt never names no tag at all.
_bp_spec_tag() {
    if declare -F acceptance_spec_tag >/dev/null 2>&1; then acceptance_spec_tag "$1"
    else printf '[%s]' "$1"; fi
}

_ZBUILD_BUILD_PROMPT_LOADED=1
# #2462: the shape of a SPEC id is the acceptance block's; loaded here too, for
# a caller that sources this file alone.
[[ -n "${_ACCEPTANCE_ID_ERE:-}" ]] \
    || source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/acceptance-block.sh" 2>/dev/null || true
# #2571 (ADR-069 §3): what is unclear to build is the design's.
# shellcheck source=../../../../scripts/lib/unclear.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/unclear.sh"
# shellcheck source=../../../../scripts/lib/outside-assumptions.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/outside-assumptions.sh"
# shellcheck source=../../../../scripts/lib/trace.sh
source "${BASH_SOURCE[0]%/*}/../../../../scripts/lib/trace.sh"
# The limits are read from the lists the checks read (ADR-069 §5).
# shellcheck source=./scope.sh
declare -F _build_private_load >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/scope.sh"
# shellcheck source=./secrets.sh
declare -F _ss_path_is_env >/dev/null 2>&1 || source "${BASH_SOURCE[0]%/*}/secrets.sh"

# _build_render_task_header <round>
# Emits the stable banner that prefixes every build prompt: the loop's round.
_build_render_task_header() {
    local round="${1:-1}"
    printf '============== ZBUILD BUILD — round %s ==============\n' "$round"
}

# _build_compose_instructions
# Emits the INSTRUCTIONS section of the framed prompt — stable loop/sentinel/
# rules text, identical across tries.
_build_compose_instructions() {
    # The persona (ADR-054) reaches the model through the provider, not this
    # text: the stage writes only its own job.
    local _framing="Your job is to edit the working tree to make the code do what the
design's steps below decide. You have Read, Edit, Write, and Bash tools available."
    # #2629 (ADR-069): what build was handed, in the rule every stage is given.
    local _trace=""; zb_trace_rule_v _trace "a design step" "a design part"
    cat <<BUILD_PROMPT
${_framing}

### How you write the change
- Make the code do what was decided for it, no more and no less:
  the simplest change that makes every requirement's test pass, and that
  handles the edge cases the requirements name.
- When what was asked and what the code can do differ in a way you cannot
  close, say so in your answer rather than building something else.
- When a test fails, find out why it fails before you change anything else.
- ${_trace} A failing test is a finding. Take out a change the branch already
  has that traces to neither.
- A finding you were given is fixed in files a design step's areas hold;
  when its fix needs another file, raise a finding (fix: design-part) asking
  for a step whose areas hold it.
- An answer fixed to a finding names a file you changed for it, under it:
  quote: <file> | <a line you added>.
- When a step is gone from the design, undo what you built for it, unless the
  current design's steps now name it: the branch's change holds only what the
  current steps and tests ask for.

### When something is unclear
${ZB_UNCLEAR_NOT_YOURS}

### What the change assumes about the world outside it
${ZB_OUTSIDE_ASSUMPTIONS_RULE}
Handle each outside assumption the change makes as the design says; one the
design did not name, handle in the code and say so in your answer.

### How your work is kept
- You make code changes via Edit/Write/Bash. What you change stays in the
  working tree: if you do not finish, the next try continues from it, and your
  notes file (in the rules below) carries what you learned.
- Write your notes file first, and add each thing you find to it
  before your next step. If you are cut off, your notes are what the next try
  starts from.
- Do NOT emit a unified diff in your response — the pipeline derives the
  canonical \`diff.patch\` artifact from \`git diff HEAD\` automatically.

### Saying you are done
Emit \`LOOP_COMPLETE\` on its own line as the FINAL line of your response
WHEN the implementation is complete — whether you just finished it OR
it was already done before you started. If the branch already contains
the required changes (check \`git log\` for commits + \`git diff\` for any
remaining gap) AND no stage under Previous work has failed findings left to
answer, emit \`LOOP_COMPLETE\` immediately. Do NOT keep iterating when there is
nothing left to do. Every finding you are given is answered in your records
file (below): fixed (you changed something for it), wrong (it does not hold,
and why) or not-mine (your job cannot fix it, and why). A finding with no answer
stays open, and is shown to you again.

### When a finding does not reproduce
If a failing stage names a test and that test PASSES when you run it on this
tree, say so and stop. Answer that finding in your records file:

    <its id>: wrong — not reproduced: <the path you ran>

one for each finding. This is a REPORT, not a verdict: the pipeline re-runs the
stage that raised the finding to check. Do not keep searching for the cause of
a failure you cannot produce, and do not change code to chase one.

### When a test is wrong
If a test fails on code that already does what its requirement says — the test
itself cannot pass — do not change the code to chase it; you may not change the
test. Answer that finding as soon as you are sure, in your records file, and
stop working on that test:

    <its id>: not-mine — the test is wrong: <test file>: <why>
    fix: test

Say exactly why it cannot pass. The test is fixed from this answer, by whoever
writes the tests.

### When a test should change
If a test checks behaviour this change is meant to alter — it pins the old
output, value or rule — the test must change, and you leave the test as it is.
Answer its finding in your records file:

    <its id>: not-mine — the test must change: <test file>: <why>
    fix: test

or, when the design must settle it:

    <its id>: not-mine — the design must settle <what>: <why>
    fix: design-part

Say what the test pins and what the change makes it.

You know a test is wrong by a check, not by a feeling. If the test fails the
same way with your change set aside (git stash), your change did not cause it:
find what in the test makes it fail, give that answer, and stop.

### When a test leaves something behind
A test that leaves something behind — an exported variable, a file outside its
own folder, a background process — breaks the tests after it. Which of three it
is decides what you do:
1. Your code puts it where it should not: change the code to write where it is
   told (TMPDIR, HOME, or a folder the caller passes in).
2. The code is meant to leave it, and the test does not clean it up: you may
   not change the test. Answer, in your records file:

    <its id>: not-mine — the test is wrong: <test file>: needs cleanup of <what>
    fix: test

3. Every test needs the same guard: it belongs in the shared test helpers,
   which are in the test folders — answer the finding not-mine, fix: test,
   saying the test must change: <helper file>: needs <the guard>.

### Running tests
- Do NOT run \`npm test\`, the full suite, or \`npm run lint\` — the pipeline
  runs them and their results are under Previous work.
- Start from the test files listed under Previous work, and the requirements
  each covers. Run a test file only to see whether a failure still holds
  (below) or after you change the code it checks, and only that test file. A
  command that runs longer than ~2 minutes can cost you the whole call.
- A failed stage under Previous work shows what failed when that stage ran; the
  code may have changed since, so run that one test file once, before you work
  on it, to see whether it still fails, and start from the failing line it shows.

### Data another part of the code writes
When your change reads data that another part of the code writes — a file, a
record, a field, a message — open the code that writes it and use the names
and shapes it really produces, and when it produces them; never assume them.

### Commit message (#608)
Before the final \`LOOP_COMPLETE\` line, emit a single line of the form:

    COMMIT_SUMMARY: <one-line description of this iteration's change>

Keep it under 72 characters, present tense, imperative mood (e.g.
"add foo parser" not "added"). The pipeline uses this as the git commit
message for the per-iteration commit it creates on your behalf. If you
omit this line the pipeline falls back to the design's title.
BUILD_PROMPT
}

# Each limit from the list its check reads; names the redaction hides (ADR-004) said in words it keeps.
_build_compose_limits() {
    local _globs _env _ok _priv=""
    zb_test_path_globs_v _globs "${1:-}"
    printf -v _env '%s, ' "${_SS_ENV_NAMES[@]}"; printf -v _ok '%s, ' "${_SS_ENV_OK[@]}"
    _env="${_env//.env/dot-env}" _ok="${_ok//.env/dot-env}"
    _build_private_load "${1:-}"
    (( ${#_BUILD_PRIVATE_PATTERNS[@]} > 0 )) && _priv=", or on the repository's private list (each such path is shown to you as <private>),"
    cat <<BUILD_LIMITS
### The files you may change
You change only files a design step's areas hold, and none in the test folders (${_globs// /, }). Every file in the test folders — a test, a fixture, a test helper — is written apart from this change: a change you make there is put back.
A change to a path outside the repository or inside its git folder${_priv} is put back. An environment file (named ${_env%, }; not ${_ok%, }), or a secret, credential, token or private key in any file you change, is refused.

### Rules
- Do not run \`git commit\` — the pipeline owns commit semantics.
- NEVER run a command that mutates git branch state or the working tree —
  no \`git checkout -b\`/\`switch\`/\`commit\`/\`push\`/\`tag\`/\`reset\`. You are running
  INSIDE the pipeline's own checkout; switching or creating a branch hijacks the
  run. The pipeline owns the branch.
- If you must exercise a command you are building (or any command that could
  publish, tag, push, or otherwise mutate state), run it in \`--dry-run\` mode.
  Do everything you can to verify behavior without side effects.
- Keep changes minimal and aligned with the design: change what the task needs.
- Clean up scratch siblings of the files you edit (\`*.bak\`, \`*.orig\`,
  \`*.rej\`, \`*.head\`, \`*.tmp\`, \`*~\`). \`sed -i.bak\` and
  \`git show HEAD:f > f.head\` both leave one behind — prefer \`sed -i\` with no
  suffix, and delete any comparison scratch before you finish. A new scratch
  file is removed for you; every other file you leave is part of your change.
BUILD_LIMITS
}

# _build_compose_prompt_body <output_file> <task_header> <plan_payload>
#   <instructions> <design_decisions> <acceptance_testfiles>
#   <acceptance_spec_ids> <iter_n> [limits]
# #2308: build's own three parts — what it owns (the instructions), what it
# judges against (the task, the design, the acceptance tests), and what it must
# not do — written to <output_file>. Earlier stages' outputs are not composed
# here: they reach build under the engine's Previous work (ADR-067 §2). The
# task header is not part of the prompt: a banner saying "iter N/M" told the
# model a different thing from the loop it was in.
_build_compose_prompt_body() {
    local _prompt_input_file="$1"
    local _task_header="$2"
    local _plan_payload="$3"
    local _instructions="$4"
    local _design_decisions="$5"
    local _acceptance_testfiles="$6"
    local _acceptance_spec_ids="$7"
    local _iter_n="$8"
    local _limits="${9:-}"
    : "$_task_header" "$_iter_n"

    {
        printf '## What you own\n'
        printf '%s\n\n' "$_instructions"
        printf '## What you judge against\n'
        printf "### THE DESIGN'S STEPS (the code work, in order)\n"
        printf '%s\n' "$_plan_payload"
        if [[ -n "$_design_decisions" ]]; then
            printf '\n### DESIGN DECISIONS (honor these: they say why the steps are as they are)\n'
            printf '%s\n' "$_design_decisions"
        fi
        if [[ -n "$_acceptance_testfiles" ]]; then
            printf '\n### ACCEPTANCE TESTS (you MUST make these pass)\n'
            # #2269: build can only change code, so it is asked only for that.
            # The example is a SPEC of this design: its ids are design's (#2678).
            local _bp_ex="${_ZBD_SPECS[0]:-}"
            printf 'These tests were written before your code. Make them pass by changing code only. Each requirement below is checked by the assertion labelled with its tag%s.\n' \
                "${_bp_ex:+ (for $_bp_ex: $(_bp_spec_tag "$_bp_ex"))}"
            local _at_tf
            while IFS= read -r _at_tf; do
                [[ -n "$_at_tf" ]] && printf -- '- %s\n' "$_at_tf"
            done <<< "$_acceptance_testfiles"
        fi
        if [[ -n "$_acceptance_spec_ids" ]]; then
            printf '\nWhat each SPEC requires:\n'
            local _rq_sid _rq_text _rq_line
            while IFS= read -r _rq_line; do
                [[ -n "$_rq_line" ]] || continue
                [[ "$_rq_line" == *$'\t'* ]] || continue
                _rq_sid="${_rq_line%%$'\t'*}"; _rq_text="${_rq_line#*$'\t'}"; _rq_text="${_rq_text%$'\t'doc}"
                [[ -n "$_rq_text" ]] && printf -- '- %s %s\n' "$(_bp_spec_tag "$_rq_sid")" "$_rq_text"
            done <<< "$_acceptance_spec_ids"
        fi
        if [[ -n "$_acceptance_spec_ids" ]]; then
            printf '\n### REQUIREMENTS YOUR CODE MUST MEET\n'
            printf 'Your change is done when the test for every requirement below passes.\n'
            # #1978: each line is "SPEC-n<TAB>requirement". Naming the id alone
            # made the demand a SHAPE requirement — "an assertion tagged
            # [SPEC-n] that fails at baseline" — satisfiable by an assertion
            # about any field. A line with no tab is an id whose text could not
            # be resolved; it degrades to the id-only form rather than dropping.
            local _sid _stext _sline
            while IFS= read -r _sline; do
                [[ -n "$_sline" ]] || continue
                _sid="${_sline%%$'\t'*}"
                _stext=""
                [[ "$_sline" == *$'\t'* ]] && _stext="${_sline#*$'\t'}"
                if [[ "$_stext" == *$'\t'doc ]]; then
                    # #2525 (ADR-069 §4): a doc has no test.
                    printf -- '- %s %s\n' "$(_bp_spec_tag "$_sid")" "${_stext%$'\t'doc}"
                    printf -- '  → a doc change: make the doc say this; no test checks it\n'
                elif [[ -n "$_stext" ]]; then
                    printf -- '- %s %s\n' "$(_bp_spec_tag "$_sid")" "$_stext"
                    printf -- '  → its test is already written; make it pass\n'
                else
                    printf -- '- %s — its test is already written; make it pass\n' "$(_bp_spec_tag "$_sid")"
                fi
            done <<< "$_acceptance_spec_ids"
        fi
        printf '\n## What you must not do\n'
        if [[ -n "$_acceptance_testfiles" ]]; then
            # #2163: a fact about THIS stage's permissions — never a claim about
            # who else does what (ADR-068: stages do not name stages).
            printf 'The acceptance testfiles listed above are read-only for this stage, as is every file in the test folders: a change to them is put back. They are the contract you implement against, written before your implementation existed. When an assertion fails, fix your code. If it fails the same way with your change set aside, the test is wrong: answer as "When a test is wrong" says, and do not edit it. You MUST NOT weaken, delete, retag or re-author any assertion.\n\n'
        fi
        [[ -n "$_limits" ]] && printf '%s\n' "$_limits"
    } > "$_prompt_input_file"
}
