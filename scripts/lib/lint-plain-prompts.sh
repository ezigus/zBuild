#!/usr/bin/env bash
# scripts/lib/lint-plain-prompts.sh — #2269 (ADR-067)
#
# Model-facing text speaks plainly. Engine-internal words leak into the text
# sent to models and are read in their everyday sense: in #2032 run 37066151065
# design listed an event-name list as "WIRING", the gate fed back "WIRING …
# inert", and test-author satisfied the measure with a test that greps the file.
#
# This lint reads what a model receives, from the files listed in
# tests/model-facing-sources.txt (the no-stage test reads the same list):
#   - heredoc bodies (prompts);
#   - `stage_summary_write` calls and their continuation lines (a stage summary
#     is read by every later stage — ADR-067 §8);
#   - `clauses+=(` lines (the acceptance gate builds its feedback from them);
#   - for a file listed with the word `printf` after it, every printf line (the
#     prompt blocks built that way: checkpoint, budget note, repo rules);
#   - whole .md prompt files.
# Logging (error/warn/info), events and jq programs are not model-facing.
# It refuses engine-internal vocabulary and maintainer notes:
#   - internal check names: NEGCTL, REACHABILITY, inert, tautolog*, WIRING_MISSING, WIRING_IS_TEST,
#     UNCLASSIFIED, GUARD_REGRESSED, "negative control";
#   - the retired [guard] tag (#2304, ADR-069 §3): a model offered it writes it
#     back, and the design-gate refuses it;
#   - maintainer notes and internals: ADR-<n>, _TPL_*.
#   - the retired answer "nothing to do — …" (ADR-068 §4): an answer is done,
#     wrong or not mine, and "nothing to do" read as wrong whatever it meant;
#   - a quote asked for as <file>:"<text>" (#2519, ADR-067 §6): the model escapes
#     the quote marks and backticks inside it, and the quote is refused; a
#     quote is <file> | <one line>;
# It also refuses text that tells a stage to skip part of its own job (#2308,
# ADR-067 §2): "is proven by the pipeline itself … never judge it here" told two
# stages to leave what the issue required unchecked. The phrases are the ones
# found in the tree; say what the stage owns instead.
# Parser keys the engine reads back (WIRING:, TESTFILES:, LOOP_COMPLETE, BLOCKED:)
# are allowed: the plain question sits beside them in the prompt.
#
# A heredoc that is not model-facing (a jq program, a JSON template) is exempted
# by `# not-model-facing` on its opening line.
#
# Usage: bash scripts/lib/lint-plain-prompts.sh [repo_root]
# Exit:  0 = clean; 1 = a forbidden word in model-facing text, or a listed file is missing.
set -euo pipefail

ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)}"
LIST="$ROOT/tests/model-facing-sources.txt"
[[ -f "$LIST" ]] || { echo "lint-plain-prompts: no $LIST" >&2; exit 1; }

# One extended regex; matched case-sensitively except where noted in the class.
FORBIDDEN='NEGCTL|REACHABILITY|[Ii]nert|[Tt]autolog|WIRING_MISSING|WIRING_IS_TEST|UNCLASSIFIED|GUARD_REGRESSED|[Nn]egative control|ADR-[0-9]+|_TPL_[A-Z]|RESOLVE|\[guard\]|nothing to do —|(>|\.[a-z]+):"'

# Phrases that tell a stage to leave part of its own job undone.
SKIP_JOB='[Nn]ever judge|proven by the pipeline|[Nn]ever a gap|not yours to|[Nn]ot your job|[Kk]eep every other|[Dd]o not re-verify|[Nn]ever change, move or remove|is checked later'

bad=0 files=0
# A model sees a variable's VALUE, never its name: strip $name / ${…} first.
_check() {   # _check <file> <lineno> <line>
    local _s="$3"
    # #2460: a phrase that wraps onto this line from the last is read across
    # them — the line before is checked with this one, and what either already
    # reports on its own is not reported twice.
    local _pair="${_PP_PREV:-} ${3#"${3%%[![:space:]]*}"}" _alone="$3"
    _PP_PREV="$3"
    if ! [[ "$_alone" =~ $FORBIDDEN || "$_alone" =~ $SKIP_JOB ]] \
        && ! [[ "${_PP_PREVSTRIP:-}" =~ $FORBIDDEN || "${_PP_PREVSTRIP:-}" =~ $SKIP_JOB ]]; then
        while [[ "$_pair" =~ (\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*) ]]; do _pair="${_pair/"${BASH_REMATCH[1]}"/}"; done
        if [[ "$_pair" =~ $SKIP_JOB || "$_pair" =~ $FORBIDDEN ]]; then
            echo "lint-plain-prompts: $1:$2 has, across this line and the one before, \"${BASH_REMATCH[0]}\" — say what the model must do, in plain words (ADR-067)" >&2
            bad=$((bad + 1))
        fi
    fi
    _PP_PREVSTRIP="$3"
    while [[ "$_s" =~ (\$\{[^}]*\}|\$[A-Za-z_][A-Za-z0-9_]*) ]]; do
        _s="${_s/"${BASH_REMATCH[1]}"/}"
    done
    [[ "$_s" =~ $FORBIDDEN ]] && _report_forbidden_words "$1" "$2" "$_s"
    if [[ "$_s" =~ $SKIP_JOB ]]; then
        echo "lint-plain-prompts: $1:$2 tells a stage to skip part of its own job (\"${BASH_REMATCH[0]}\") — say what the stage owns instead (ADR-067)" >&2
        bad=$((bad + 1))
    fi
    return 0
}
_report_forbidden_words() {   # <file> <lineno> <line>
    local hit; hit="$(grep -oE "$FORBIDDEN" <<< "$3" | tr '\n' ' ')"
    echo "lint-plain-prompts: $1:$2 uses ${hit% } — say what the model must do, in plain words (ADR-067)" >&2
    bad=$((bad + 1))
}

while IFS= read -r entry || [[ -n "$entry" ]]; do
    entry="${entry%%#*}"
    read -r rel mode <<< "$entry" || true
    [[ -n "${rel:-}" ]] || continue
    mode="${mode:-}"
    f="$ROOT/$rel"
    if [[ ! -f "$f" ]]; then
        echo "lint-plain-prompts: tests/model-facing-sources.txt lists $rel, which does not exist" >&2
        bad=$((bad + 1)); continue
    fi
    files=$((files + 1))
    n=0; _PP_PREV=""; _PP_PREVSTRIP=""
    if [[ "$f" == *.md ]]; then
        while IFS= read -r line || [[ -n "$line" ]]; do
            n=$((n + 1))
            _check "$rel" "$n" "$line"
        done < "$f"
        continue
    fi
    term="" cont=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        n=$((n + 1))
        trimmed="${line#"${line%%[![:space:]]*}"}"
        # A stage summary call, and the lines it continues onto with `\`.
        if [[ -z "$term" && ( $cont -eq 1 || "$trimmed" == stage_summary_write* || "$trimmed" == *"clauses+=("* \
              || ( "$mode" == printf && "$trimmed" == printf* ) ) && "$trimmed" != \#* ]]; then
            _check "$rel" "$n" "$line"
            if [[ "$line" == *'\' ]]; then cont=1; else cont=0; fi
            continue
        fi
        # A comment line ends a `\` continuation: what follows is code again.
        [[ "$trimmed" == \#* ]] && cont=0
        if [[ -n "$term" ]]; then
            local_line="${line#"${line%%[!$'\t']*}"}"   # <<- strips leading tabs
            if [[ "$line" == "$term" || "$local_line" == "$term" ]]; then term=""; continue; fi
            _check "$rel" "$n" "$line"
            continue
        fi
        # A heredoc opener: <<WORD, <<-WORD, <<'WORD', <<"WORD".
        if [[ "$line" =~ \<\<-?[[:space:]]*[\'\"]?([A-Za-z_][A-Za-z0-9_]*)[\'\"]? ]]; then
            [[ "$line" == *"# not-model-facing"* ]] && { skip="${BASH_REMATCH[1]}"; term="";
                while IFS= read -r line || [[ -n "$line" ]]; do n=$((n + 1)); [[ "${line#"${line%%[!$'\t']*}"}" == "$skip" ]] && break; done; continue; }
            term="${BASH_REMATCH[1]}"
        fi
    done < "$f"
done < "$LIST"

if [[ $bad -gt 0 ]]; then
    echo "lint-plain-prompts: $bad problem(s) in $files model-facing source(s)" >&2
    exit 1
fi
echo "lint-plain-prompts: $files model-facing source(s) checked, plain"
