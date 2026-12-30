#!/usr/bin/env bash
# core/router/tool-hook.sh [guard...] <deadline_epoch> <notes_file> — Claude
# Code's PreToolUse hook for one model call: it is asked before every tool the
# call (or a subagent it starts) uses, and allows it or refuses it with a reason
# the model reads as the tool's result.
#
# Time is up (ADR-021, amended 2026-11-08, #2503; 2026-11-10, #2517): the
# deadline is the call's time limit; --time-limit and --turn-limit (#2584) are
# the limits it was given, which the warning states. From the first tool call after it, every
# tool but reading, writing or editing the stage's notes file is refused, and
# the model is told to write its notes and give its final reply; the router
# kills the call only a grace later. A deadline of 0 is none. #2543: the notes
# file may be read, since Claude Code refuses to overwrite a file the call has
# not read; a loop call is given its done word (--done-word) and told it has
# not finished, so must not end with it.
#
# Guards (#2507, ADR-003 §3), before the deadline:
#   --git-only           the shell runs only git diff, git log, git show and
#                        git status, with nothing chained and no --output
#   --gh-read            (#2584, read-github) the shell runs zbuild-gh-get
#                        <endpoint> [jq-filter] (core/router/gh-get.sh, which
#                        builds gh's argv itself) and no gh command line: one or
#                        two plain or quoted words, nothing chained, expanded or
#                        redirected, nothing that looks like a secret
#   --secret-dir <dir>   the folder holding the call's GitHub token: no tool
#                        reads in it or searches a folder holding it, and no git
#                        command names it, an ancestor, a path through .., ~ or $
#   git's --no-index (it reads any file) is refused under --git-only
#   --repo <dir> --code-copy <dir> --test-glob <glob>
#                        reading or searching a file of the working copy
#                        outside the test folders is refused, naming the same
#                        file in the copy of the code from before the change
#                        (ADR-067 §7); files in the test folders and the copy
#                        stay readable
#   --read-dir <dir>     (#2660, ADR-003 §4, repeatable) Read, Grep and Glob
#                        reach only these folders and the notes file, the path
#                        resolved first (~, .., the call's folder, links); and
#                        none of them runs when what a secret is cannot be loaded
#   --mask-log <log>     (#2660, ADR-004) once <log> says a result was redacted, no
#                        write or command may add <secret> (the notes file aside)
# And always: a subagent asked for by its own model is refused — it runs on the
# call's model (ADR-003); a web search or fetch holding text that looks like a
# secret is refused (ADR-004).
#
# MEASURED on CLI 2.1.319 (#2503, #2507): under --permission-mode
# bypassPermissions a PreToolUse `deny` is honoured and its reason reaches the
# model; the hook sees a subagent's tool calls too; the subagent tool is named
# Agent in the hook's input (Task in --tools).
#
# tool-hook.sh --mask-reads <log> (#2660, ADR-004) is the call's PostToolUse
# hook for Read, Grep and Glob: it replaces a result that holds a secret value
# with one that does not, and notes it in <log> for the router. A result it
# cannot check ends the model's turn.
#
# Claude runs it with the call's tool input as JSON on stdin; it prints nothing
# to allow, or a deny decision. Builtins but for one jq, and only for a tool a
# guard reads.

if [[ "${1:-}" == --mask-reads ]]; then
    log="${2:-}" out=""
    # One jq: "same" when nothing matched, else the answer. Nothing is a failure.
    # The $ names in the program are jq's.
    # shellcheck disable=SC2016
    # shellcheck source=../../scripts/lib/secret-patterns.sh
    if source "${BASH_SOURCE[0]%/*}/../../scripts/lib/secret-patterns.sh" 2>/dev/null \
        && out="$(zbuild_mask_secrets_jq '.tool_response as $r | ($r | zb_mask_secrets) as $m
            | if $m == $r then "same"
              else {hookSpecificOutput: {hookEventName: "PostToolUse", updatedToolOutput: $m}} end' -c 2>/dev/null)" \
        && [[ -n "$out" ]]; then
        [[ "$out" == '"same"' ]] && exit 0
        # A redaction the run cannot be told of is withheld.
        printf 'redacted\n' 2>/dev/null >> "$log" && { printf '%s\n' "$out"; exit 0; }
    fi
    printf 'withheld\n' 2>/dev/null >> "$log"
    printf '%s\n' '{"continue":false,"stopReason":"A read result could not be checked for secrets, or its redaction could not be noted, so the turn is ended."}'
    exit 0
fi

git_only=0 gh_read=0 secret_dir="" code_copy="" repo="" done_word="" time_limit="" turn_limit=""
globs=() places=() mask_log=""
declare -A links=() resolved=()
while [[ $# -gt 2 ]]; do
    case "$1" in
        --git-only)   git_only=1; shift ;;
        --gh-read)    gh_read=1; shift ;;
        --secret-dir) secret_dir="${2%/}"; shift 2 ;;
        --read-dir)   places+=("$2"); shift 2 ;;
        --mask-log)   mask_log="$2"; shift 2 ;;
        --repo)       repo="${2%/}"; shift 2 ;;
        --code-copy)  code_copy="${2%/}"; shift 2 ;;
        --test-glob)  globs+=("$2"); shift 2 ;;
        --done-word)  done_word="$2"; shift 2 ;;
        --time-limit) time_limit="$2"; shift 2 ;;
        --turn-limit) turn_limit="$2"; shift 2 ;;
        *) shift ;;
    esac
done
deadline="${1:-0}" notes="${2:-}"
input=""; IFS= read -r -d '' input || true

# The one JSON string writer (scripts/lib/json-text.sh). A hook that cannot load
# it refuses every tool: a guard fails closed.
# shellcheck source=../../scripts/lib/json-text.sh
source "${BASH_SOURCE[0]%/*}/../../scripts/lib/json-text.sh" 2>/dev/null || {
    printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Refused: the tool hook could not load its library, so no tool may run."}}'
    exit 0
}
_deny() {
    local r; zb_json_str_v r "$1"
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$r"
    exit 0
}

# _gh_get_form <command> — rc 0 when <command> is `zbuild-gh-get` and one or
# two words, each plain ([A-Za-z0-9._/,:%+@-], = past its first character) or
# quoted: in single quotes anything, in double quotes no $ or `, and a backslash
# only before " or \. Nothing else reaches the shell, so nothing is chained,
# expanded or redirected; the wrapper checks the words themselves. Otherwise
# rc 1, and gh_why says what was wrong when it can.
gh_why=""
_gh_get_form() {
    local c="$1" i=0 n=${#1} ch nx q="" w="" inw=0 wq=0 first="" firstq=0 nw=0
    gh_why=""
    [[ "$c" == zbuild-gh-get || "$c" == "zbuild-gh-get"[[:space:]]* ]] || return 1
    while (( i < n )); do
        ch="${c:i:1}"
        if [[ "$q" == "'" ]]; then
            if [[ "$ch" == "'" ]]; then q=""; else w+="$ch"; fi
        elif [[ "$q" == '"' ]]; then
            case "$ch" in
                '"') q="" ;;
                '\') nx="${c:i+1:1}"
                     [[ "$nx" == '"' || "$nx" == '\' ]] || { gh_why="a backslash in double quotes may only come before \" or \\"; return 1; }
                     w+="$nx"; i=$(( i + 1 )) ;;
                '$'|'`') gh_why="nothing may be expanded (\$ or \`): put the words in single quotes"; return 1 ;;
                $'\n'|$'\r') gh_why="a command is one line"; return 1 ;;
                *) w+="$ch" ;;
            esac
        else
            case "$ch" in
                ' '|$'\t')
                    if (( inw )); then
                        nw=$(( nw + 1 )); (( nw == 1 )) && { first="$w"; firstq=$wq; }
                        w="" inw=0 wq=0
                    fi ;;
                "'"|'"') q="$ch"; inw=1; wq=1 ;;
                [A-Za-z0-9._/,:%+@-]) w+="$ch"; inw=1 ;;
                '=') (( inw )) || { gh_why="a word may not start with ="; return 1; }; w+="$ch" ;;
                '?'|'*'|'['|']'|'{'|'}'|'&'|'|')
                    gh_why="an endpoint with a query (?, &) and a filter (|, [, ], *, {, }) go in single quotes, as data"; return 1 ;;
                *) gh_why="\"$ch\" may not stand outside quotes: nothing may be chained, expanded or redirected"; return 1 ;;
            esac
        fi
        i=$(( i + 1 ))
    done
    [[ -z "$q" ]] || { gh_why="a quote is not closed"; return 1; }
    if (( inw )); then nw=$(( nw + 1 )); (( nw == 1 )) && { first="$w"; firstq=$wq; }; fi
    [[ "$first" == zbuild-gh-get ]] && (( !firstq )) || return 1
    (( nw >= 2 && nw <= 3 )) || { gh_why="zbuild-gh-get takes an endpoint and, if wanted, one jq filter"; return 1; }
    return 0
}

# _near_secret <path> [above] — rc 0 when <path> is the secret folder, inside
# it, passes through .., or (with [above]) is a folder that holds it. A path
# not absolute is the working folder's; /private is macOS's alias of /var.
_near_secret() {
    local p="$1" above="${2:-}" v
    [[ "$p" == /* ]] || p="$PWD/$p"
    [[ "/$p/" == */../* ]] && return 0
    while [[ "$p" == *//* ]]; do p="${p//\/\//\/}"; done
    while [[ "$p" == */./* ]]; do p="${p//\/.\//\/}"; done
    p="${p%/.}"; p="${p%/}"
    for v in "$secret_dir" "${secret_dir#/private}" "/private$secret_dir"; do
        while [[ "$v" == *//* ]]; do v="${v//\/\//\/}"; done
        [[ "$p" == "$v" || "$p" == "$v"/* ]] && return 0
        [[ -n "$above" && ( -z "$p" || "$v" == "$p"/* ) ]] && return 0
    done
    return 1
}

# _git_spares_secret <command> — rc 0 when no word of the git command (quotes
# aside, and each --opt=value's value) could name the secret folder: no ~ or $,
# no path into it, above it or through .., no glob in a full path.
_git_spares_secret() {
    local s="$1" w v
    [[ "$s" == *'$'* || "$s" == *'~'* ]] && return 1
    s="${s//[\"\'\\]/}"
    local -a ws=()
    local IFS=$' \t'
    read -ra ws <<< "$s"
    for w in "${ws[@]}"; do
        for v in "$w" "${w#*=}"; do
            [[ "$v" == /* && "$v" == *[\*\?\[]* ]] && return 1
            _near_secret "$v" 1 && return 1
        done
    done
    return 0
}

# _resolve_v <var> <absolute path> [lexical] — <path> with . and .. taken out and,
# but for [lexical], each link followed as the system follows it. rc 1 on a
# link that cannot be read or a chain of more than 40.
_resolve_v() {
    local -n _rv="$1"
    local rest="$2" lexical="${3:-}" out="" part t hops=0 key="${3:-} $2"
    [[ -z "${resolved["$key"]-}" ]] || { _rv="${resolved["$key"]}"; return 0; }
    while [[ -n "$rest" ]]; do
        part="${rest%%/*}"
        if [[ "$rest" == */* ]]; then rest="${rest#*/}"; else rest=""; fi
        case "$part" in
            ""|.) continue ;;
            ..) out="${out%/*}"; continue ;;
        esac
        if [[ -z "$lexical" && -L "$out/$part" ]]; then
            hops=$(( hops + 1 )); (( hops <= 40 )) || return 1
            # read, not $( ), which drops a target's own trailing newlines.
            t="${links["$out/$part"]-}"
            if [[ -z "$t" ]]; then
                IFS= read -r -d '' t < <(readlink "$out/$part")
                t="${t%$'\n'}"
                [[ -n "$t" ]] || return 1
                links["$out/$part"]="$t"
            fi
            [[ "$t" == /* ]] && out=""
            rest="$t${rest:+/$rest}"
        else
            out+="/$part"
        fi
    done
    _rv="${out:-/}"; resolved["$key"]="$_rv"
}

# _abs_v <var> <path> <folder> — <path> as the tool reads it: ~ as HOME, a
# relative one from <folder>. rc 1 for ~user.
_abs_v() {
    local -n _av="$1"
    local p="$2"
    # shellcheck disable=SC2088  # the tilde is matched as text, not expanded
    case "$p" in
        '~')   p="${HOME:-}" ;;
        '~/'*) p="${HOME:-}/${p#??}" ;;
        '~'*)  return 1 ;;
    esac
    [[ "$p" == /* ]] || p="$3${p:+/$p}"
    _av="$p"
}

# What the CLI's own trim() drops from a path: more than [[:space:]] knows.
_BLANKS=(' ' $'\t' $'\n' $'\r' $'\v' $'\f' $'\xc2\xa0' $'\xef\xbb\xbf' $'\xe1\x9a\x80'
    $'\xe2\x80\x80' $'\xe2\x80\x81' $'\xe2\x80\x82' $'\xe2\x80\x83' $'\xe2\x80\x84'
    $'\xe2\x80\x85' $'\xe2\x80\x86' $'\xe2\x80\x87' $'\xe2\x80\x88' $'\xe2\x80\x89'
    $'\xe2\x80\x8a' $'\xe2\x80\xa8' $'\xe2\x80\xa9' $'\xe2\x80\xaf' $'\xe2\x81\x9f' $'\xe3\x80\x80')

# _forms_v <array> <path> — each way the tool may take <path>: as written, with
# the blanks around it dropped, and each of those in Unicode's composed form
# (NFC). rc 1 when that form cannot be made.
_forms_v() {
    local -n _fv="$1"
    local t="$2" was="" b f n
    while [[ "$t" != "$was" ]]; do
        was="$t"
        for b in "${_BLANKS[@]}"; do t="${t#"$b"}"; t="${t%"$b"}"; done
    done
    _fv=("$2")
    [[ "$t" == "$2" ]] || _fv+=("$t")
    local LC_ALL=C
    for f in "${_fv[@]}"; do
        [[ "$f" == *[!$'\001'-$'\177']* ]] || continue
        n="$(perl -MUnicode::Normalize -CSDA -e 'print NFC($ARGV[0]), "x"' -- "$f" 2>/dev/null)" || return 1
        n="${n%x}"
        [[ -n "$n" ]] || return 1
        [[ "$n" == "$f" ]] || _fv+=("$n")
    done
    return 0
}

# _in_places <absolute path> — rc 0 when it is the notes file, or lies in a place,
# both as the system resolves it and with its .. taken out first: a tool may do
# either.
_in_places() {
    local lex r d rd nr="" v ok
    _resolve_v lex "$1" lexical
    # The notes file and its folder are not followed: a link there is judged as
    # any other, by where it leads.
    if [[ -n "$notes" ]]; then
        d="${notes%/*/*}"
        _resolve_v nr "${d:-/}" && nr="${nr%/}/${notes#"$d"/}" || nr=""
    fi
    for v in "$1" "$lex"; do
        _resolve_v r "$v" || return 1
        [[ -n "$nr" && "$r" == "$nr" ]] && continue
        ok=""
        for d in "${places[@]}"; do
            [[ "$d" == /* ]] || d="$PWD/$d"
            _resolve_v rd "$d" || continue
            rd="${rd%/}"
            [[ "$r" == "$rd" || "$r" == "$rd"/* ]] && { ok=1; break; }
        done
        [[ -n "$ok" ]] || return 1
    done
    return 0
}

_outside() {
    local list="" d
    for d in "${places[@]}"; do list+="${list:+, }$d"; done
    _deny "Refused: $1 is outside the places this call may read. It may read only what is in these folders: $list${notes:+, and its notes file, $notes}."
}

# _reaches <tool> <path> <folder> <what is named> — refuses unless every way the
# tool may take <path> stays in the places and out of the token folder. Sets
# reached to the first, the path as written.
reached=""
_reaches() {
    local tool="$1" f abs above=""
    local -a forms=()
    [[ "$tool" == Grep ]] && above=1
    _forms_v forms "$2" || _deny "Refused: $4 has characters whose composed form cannot be checked here. Name it another way."
    reached=""
    for f in "${forms[@]}"; do
        { _abs_v abs "$f" "$3" && _in_places "$abs"; } || _outside "$4"
        [[ "$tool" != Glob && -n "$secret_dir" ]] && _near_secret "$abs" "$above" \
            && _deny "Refused: $4 holds, or is above, the folder of the engine's GitHub token, which no tool reads. Read or search elsewhere."
        [[ -n "$reached" ]] || reached="$abs"
    done
}

# _fence <tool> <path> <pattern> <call's folder> — refuses a read, search or
# listing that reaches outside the places. A Glob's pattern names files too: its
# part before the first wildcard is a folder, and what follows may not climb.
_fence() {
    local tool="$1" path="$2" pat="$3" cwd="${4:-$PWD}" folder lit="" rest="" part
    [[ "$tool" == Read && -z "$path" ]] && return 0
    _reaches "$tool" "$path" "$cwd" "$path"
    folder="$reached"
    [[ "$tool" == Glob && -n "$pat" ]] || return 0
    rest="$pat"
    while [[ -n "$rest" ]]; do
        part="${rest%%/*}"
        [[ "$part" == *[\*\?\[\{]* ]] && break
        lit+="$part"
        if [[ "$rest" == */* ]]; then rest="${rest#*/}"; lit+="/"; else rest=""; fi
    done
    local climbs='(^|[/{,])\.\.($|[/},])'
    [[ "$rest" =~ $climbs || "$rest" == *'{/'* || "$rest" == *',/'* || "$rest" == *'{~'* || "$rest" == *',~'* ]] \
        && _outside "the pattern $pat"
    _reaches "$tool" "$lit" "$folder" "the pattern $pat"
}

tool=""
[[ "$input" =~ \"tool_name\"[[:space:]]*:[[:space:]]*\"([A-Za-z0-9_]+)\" ]] && tool="${BASH_REMATCH[1]}"

printf -v now '%(%s)T' -1
if [[ "$deadline" =~ ^[0-9]+$ ]] && (( deadline > 0 && now >= deadline )); then
    path=""
    [[ "$tool" == Read || "$tool" == Write || "$tool" == Edit ]] && path="$(jq -r '.tool_input.file_path // ""' <<< "$input" 2>/dev/null)"
    [[ -n "$notes" && -n "$path" && "$path" == "$notes" ]] && exit 0
    # core/router/route.sh looks for this first sentence (_ROUTE_TIME_UP_WORDS).
    why="Time is up: this call has reached its time limit."
    # #2584 (ADR-027): the limits the call was given, as its prompt stated them.
    if [[ "$time_limit" =~ ^[0-9]+$ ]]; then
        if [[ "$turn_limit" =~ ^[1-9][0-9]*$ ]]; then why+=" It was given $time_limit seconds and $turn_limit turns."
        else why+=" It was given $time_limit seconds, with no limit on turns."; fi
    fi
    why+=" Stop the work you were doing."
    [[ -n "$notes" ]] && why+=" You may still use Read, Write or Edit on your notes file, $notes: read your notes file, then write what you found there, in one step."
    why+=" Then give your final reply now, with your answer to every finding you were given."
    [[ -n "$done_word" ]] && why+=" This call has not finished, so do not end your reply with $done_word."
    why+=" Every other tool is refused."
    _deny "$why"
fi

# _no_placeholder <tool> — refuses a write that would add the placeholder, once
# a read result of this call was redacted. No log is a log that was taken away.
_no_placeholder() {
    local line redacted="" ok="" f="" old="" new="" had has
    [[ -r "$mask_log" ]] || redacted=1
    [[ -n "$redacted" ]] || while IFS= read -r line; do [[ "$line" == redacted ]] && redacted=1; done < "$mask_log"
    [[ -n "$redacted" ]] || return 0
    {
        IFS= read -r -d '' ok; IFS= read -r -d '' f
        IFS= read -r -d '' old; IFS= read -r -d '' new
    } < <(jq -j '.tool_input // {} |
        ["ok", (.file_path // ""), (.old_string // ""), (.content // .new_string // .command // "")]
        | .[] | tostring | split("\u0000") | join("") + "\u0000"' <<< "$input" 2>/dev/null)
    [[ "$ok" == ok ]] || _deny "Refused: what this call asks to write could not be told."
    [[ "$1" != Bash && -n "$notes" && "$f" == "$notes" ]] && return 0
    [[ "$1" == Write && -f "$f" ]] && IFS= read -r -d '' old < "$f"
    had="${old//"<secret>"/}" has="${new//"<secret>"/}"
    (( ${#new} - ${#has} > ${#old} - ${#had} )) || return 0
    _deny "Refused: a secret value was redacted from what this call read, so <secret> is a placeholder, not the file's text. Do not write <secret> into a file or a command: the real line is still in the file, so edit around it."
}
[[ -n "$mask_log" && ( "$tool" == Write || "$tool" == Edit || "$tool" == Bash ) ]] && _no_placeholder "$tool"

case "$tool" in
    Bash)                          (( git_only || gh_read )) || exit 0 ;;
    Agent|Task)                    ;;
    WebSearch|WebFetch)            ;;
    Read|Grep|Glob)                [[ -n "$code_copy" || -n "$secret_dir" ]] || (( ${#places[@]} )) || exit 0 ;;
    *)                             exit 0 ;;
esac

# The fields a guard reads, one jq. Each ends in a NUL, its own NULs dropped, so
# no text the model chose can move another field. The path is the one the tool
# takes: a Read its file_path, a search its path.
{
    IFS= read -r -d '' f_ok; IFS= read -r -d '' f_cmd; IFS= read -r -d '' f_model
    IFS= read -r -d '' f_text; IFS= read -r -d '' f_path; IFS= read -r -d '' f_pat
    IFS= read -r -d '' f_cwd
} < <(
    jq -j --arg tool "$tool" '.cwd as $cwd | .tool_input // {} |
    ["ok", (.command // ""), (.model // ""), ((.query // "") + " " + (.url // "")),
     ((if $tool == "Read" then .file_path else .path end) // ""), (.pattern // ""), ($cwd // "")]
    | .[] | tostring | split("\u0000") | join("") + "\u0000"' <<< "$input" 2>/dev/null)

case "$tool" in
    Bash)
        c="$f_cmd"
        c="${c#"${c%%[![:space:]]*}"}"; c="${c%"${c##*[![:space:]]}"}"
        ok=""
        (( git_only )) && ok="git diff, git log, git show and git status"
        (( gh_read )) && ok+="${ok:+, and }zbuild-gh-get <endpoint> [jq-filter] (a GET of GitHub's REST API; put an endpoint with a query, and a filter, in single quotes)"
        ok="Only $ok may run here, one at a time, with nothing before or after them."
        if (( gh_read )) && _gh_get_form "$c"; then
            source "${BASH_SOURCE[0]%/*}/../../scripts/lib/secret-patterns.sh" 2>/dev/null \
                || _deny "Refused: the check for secrets could not be loaded, so nothing may leave this machine."
            shopt -s nocasematch
            if [[ "$c" =~ $_ZB_SECRET_AWS_RE || "$c" =~ $_ZB_SECRET_PEM_RE || "$c" =~ $_ZB_SECRET_CRED_RE ]]; then
                _deny "Refused: this holds text that looks like a secret (a key, token or password), which must not leave this machine. Look it up without it."
            fi
            exit 0
        fi
        (( gh_read )) && [[ -n "$gh_why" ]] && _deny "Refused: $gh_why. $ok"
        case "$c" in
            *';'*|*'&'*|*'|'*|*'$('*|*'`'*|*'>'*|*'<'*|*$'\n'*)
                _deny "Refused: this command chains or redirects. $ok" ;;
            *--output*)
                _deny "Refused: git may not write a file here (--output). $ok" ;;
            *--no-ind*)
                _deny "Refused: git diff --no-index reads any file on the machine. $ok" ;;
        esac
        if (( git_only )) && [[ "$c" =~ ^git([[:space:]]+(--no-pager|-C[[:space:]]+[^[:space:]]+))*[[:space:]]+(diff|log|show|status)([[:space:]]|$) ]]; then
            [[ -n "$secret_dir" ]] && ! _git_spares_secret "$c" \
                && _deny "Refused: this git command could reach the folder of the engine's GitHub token ($secret_dir): no path in it, above it or through .., and no ~ or \$. $ok"
            exit 0
        fi
        _deny "Refused: $c. $ok"
        ;;
    Agent|Task)
        [[ -n "$f_model" ]] && _deny "Refused: a subagent runs on this call's model. Ask for it again without naming a model."
        exit 0
        ;;
    WebSearch|WebFetch)
        # The definitions of what looks like a secret: scripts/lib/secret-patterns.sh.
        # Unreadable, nothing is checked: refuse rather than let it through.
        source "${BASH_SOURCE[0]%/*}/../../scripts/lib/secret-patterns.sh" 2>/dev/null \
            || _deny "Refused: the check for secrets could not be loaded, so nothing may leave this machine."
        shopt -s nocasematch
        if [[ "$f_text" =~ $_ZB_SECRET_AWS_RE || "$f_text" =~ $_ZB_SECRET_PEM_RE || "$f_text" =~ $_ZB_SECRET_CRED_RE ]]; then
            _deny "Refused: this holds text that looks like a secret (a key, token or password), which must not leave this machine. Search without it."
        fi
        exit 0
        ;;
esac

# Read, Grep or Glob. The token folder first, then the places (#2660).
if [[ -n "$secret_dir" && "$tool" != Glob ]]; then
    sp="$f_path" above=""
    [[ "$tool" == Grep ]] && { above=1; sp="${sp:-$PWD}"; }
    [[ -n "$sp" ]] && _near_secret "$sp" "$above" \
        && _deny "Refused: $sp holds, or is above, the folder of the engine's GitHub token, which no tool reads. Read or search elsewhere."
fi
if (( ${#places[@]} )); then
    # What a result may not hold must be known before one is returned (ADR-004).
    source "${BASH_SOURCE[0]%/*}/../../scripts/lib/secret-patterns.sh" 2>/dev/null \
        || _deny "Refused: the check for secrets could not be loaded, so what a read returns cannot be checked."
    [[ "$f_ok" == ok ]] || _deny "Refused: what this call asks to read could not be told."
    _fence "$tool" "$f_path" "$f_pat" "$f_cwd"
fi
# Glob lists names, never content.
[[ "$tool" == Glob ]] && exit 0
[[ -n "$code_copy" ]] || exit 0
p="$f_path"
if [[ -z "$p" ]]; then
    [[ "$tool" == Read ]] && exit 0
    _deny "Refused: a search with no folder searches the working copy, which holds this branch's new code. Search the copy of the code from before this change, $code_copy, or the test folders."
fi
[[ "$p" == /* ]] || p="${repo:-$PWD}/$p"
p="${p%/}"
[[ "$p" == "$code_copy" || "$p" == "$code_copy"/* ]] && exit 0
[[ -n "$repo" && ( "$p" == "$repo" || "$p" == "$repo"/* ) ]] || exit 0
[[ "$p" == "$repo" ]] && _deny "Refused: searching the whole working copy searches this branch's new code. Search the copy of the code from before this change, $code_copy, or the test folders."
rel="${p#"$repo"/}"
for g in ${globs[@]+"${globs[@]}"}; do
    # shellcheck disable=SC2053  # the glob is meant to match; a test folder itself matches as <folder>/
    [[ "$rel" == $g || "$rel/" == $g ]] && exit 0
done
_deny "Refused: $rel in the working copy holds this branch's new code. Read the existing code in the copy of the code from before this change: $code_copy/$rel. Files in the test folders can be read where they are."
