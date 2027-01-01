#!/usr/bin/env bash
# scripts/lib/lint-test-determinism.sh — tests are deterministic (ADR-012
# amendment 2026-11-08).
#
# A test never depends on a remote service or on a clock. The cache-gh-actions
# "interrupted push" test started a push, slept 0.1s and sent KILL: on an idle
# machine the push had already finished, so nothing was interrupted, and under
# load the kill landed mid-copy and the test failed. In tests/ and in each
# plugin's tests/ (not legacy-DoNotUse/) this lint fails on:
#   remote      a call to gh, claude, curl or wget in a file that installs no
#               mock for that command, or a call by absolute path, which goes
#               past any mock on PATH. A file mocks a command when it calls
#               mock_<cmd>, mock_binary <cmd> or install_envelope_mock_claude,
#               or writes a script to a path ending in /<cmd>.
#   clock       a read of the clock — $SECONDS, `date +%s` — to see how long
#               something took (#2525: on #1805 run 43093018140 a busy machine
#               turned a 15 s bound into 16 s). Check what shows the thing
#               happened — an outcome, an event, a marker — not how long it took.
#   own-code    (#2630) a definition of a function our own code defines — under
#               core/, scripts/, or plugins/ outside a plugin's tests/ — in a
#               file the test loads (sources, or a file sourced from there
#               sources; a source whose path the lint cannot read loads all of
#               it), which replaces it with a stand-in: the test then tests the
#               stand-in. A file only run as a program loads nothing. An
#               outside service is faked at our own wrapper around it, listed in
#               config/test-fake-wrappers.txt (the model call, GitHub); those
#               may be redefined. A definition in a heredoc (a fake plugin
#               written to disk) is not one, nor a spy whose body (on its
#               line) calls a copy of the original (a name with orig or real
#               as a part), nor a define-if-missing guard (declare -F <f>
#               [redirs] || <f>() {…}). A test-local helper whose name only
#               collides with a private production one is marked
#               `# determinism-ok: test-local helper`.
#   sleep-kill  a `sleep` followed, within three commands, by a `kill`: a
#               signal timed by a clock. Wait for a marker the process writes
#               at the point under test, with a timeout, then signal. A poll
#               loop (the sleep inside a loop), a background sleeper
#               (`sleep 30 &`) and `kill -0` (a liveness check) are not this.
#   unwaited    a file that sends a signal (any but 0) and never calls
#               wait_for_exit, which waits for the whole run it started; the
#               finding names its first signal.
#   clockfree   a test that takes itself off the runner's clock-free mode:
#               unsets _ZB_TEST_NO_CLOCK (export -n, declare +x), empties it,
#               or runs a program without it (env -i, unless it hands it on). Under the runner a limit ends only when the test
#               fires it (zb_test_run_firing), so no test waits one out.
# Signals sent to the engine's own processes stay real: signal handling is our
# code under test, and only the sleep that times them is refused.
#
# Only what a file runs is read: comments, quoted text and heredoc bodies
# (where mocks are written) are not calls (zb_shell_code_named). Mocks are found
# in the raw text, since a mock's name or path is often quoted (`mock_binary
# "gh"`) and its script a heredoc; so a mock's name in a string or a comment
# also counts as a mock (a known blind spot, review on #2500). A line may opt
# out with
#   # determinism-ok: <reason>
# and the reason is required. On a sleep-kill, the mark may sit on either line.
#
# Findings that predate the rule are listed in config/test-determinism-baseline.txt
# as `<kind>|<file>|<the line, trimmed>`. The list only shrinks: a finding not on
# it fails, and an entry that matches no finding fails until it is removed.
#
# Usage: bash scripts/lib/lint-test-determinism.sh [repo_root]
# Exit:  0 clean; 1 one or more findings (each printed as file:line: text).
set -euo pipefail

_LTD_DIR="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null && pwd)"
ROOT="${1:-$(cd "$_LTD_DIR/../.." && pwd)}"
BASELINE="$ROOT/config/test-determinism-baseline.txt"
# shellcheck source=shell-join.sh
source "$_LTD_DIR/shell-join.sh"

cd "$ROOT"
files=()
while IFS= read -r -d '' f; do files+=("${f#./}"); done < <(
    { [[ -d tests ]] && find ./tests -name '*.sh' -print0
      [[ -d plugins ]] && find ./plugins -path '*/tests/*' -name '*.sh' -print0; } 2>/dev/null || true)
(( ${#files[@]} > 0 )) || exit 0

# The marks and the mocks are read from each file's raw text: a mark is a
# comment, and a mock is often a script written by a heredoc.
marks="$(/usr/bin/grep -HnE '#[[:space:]]*determinism-ok:' "${files[@]}" 2>/dev/null || true)"
# Lines that take a test off the runner's clock-free mode, as written: the code
# a line runs has its quoted text blanked, so an empty value reads as any other.
clears="$(/usr/bin/grep -HnE "(unset|export[[:space:]]+-n|declare[[:space:]]+\+x)[^;&|#]*_ZB_TEST_NO_CLOCK|-u[[:space:]]+[\"']?_ZB_TEST_NO_CLOCK|_ZB_TEST_NO_CLOCK=(\"\"|'')?([[:space:];&|)]|\$)|env[[:space:]]+(-[A-Za-z]*i|--ignore-environment)([[:space:]]|\$)" "${files[@]}" 2>/dev/null || true)"
# An empty environment that hands the mode on keeps it.
envkeep="$(/usr/bin/grep -HnE "env[[:space:]]+(-[A-Za-z]*i|--ignore-environment)[[:space:]].*_ZB_TEST_NO_CLOCK=" "${files[@]}" 2>/dev/null || true)"
mocks="$(/usr/bin/grep -HoE "mock_(gh|claude|curl|wget)\b|mock_binary[[:space:]]+[\"']?(gh|claude|curl|wget)[\"']?([[:space:]]|$)|install_envelope_mock_claude|>[[:space:]]*[\"']?[^[:space:]\"']*/(gh|claude|curl|wget)[\"']?([[:space:]]|$)" \
    "${files[@]}" 2>/dev/null || true)"

# #2630: the functions our own code defines, each with its file, and the
# wrappers around outside services a test may fake. #2881: what each file
# sources, so a test is held only to the functions it loads.
prod=()
while IFS= read -r -d '' f; do prod+=("${f#./}"); done < <(
    { for d in core scripts plugins; do [[ -d "$d" ]] && find "./$d" -name '*.sh' -not -path '*/tests/*' -not -path '*/legacy-DoNotUse/*' -print0; done; } 2>/dev/null || true)
own=""
(( ${#prod[@]} > 0 )) && own="$(/usr/bin/grep -HoE '^[[:space:]]*(function[[:space:]]+)?[A-Za-z_][A-Za-z0-9_:.-]*[[:space:]]*\(\)' "${prod[@]}" 2>/dev/null \
    | sed -E 's/^([^:]*):[[:space:]]*(function[[:space:]]+)?/\1|/; s/[[:space:]]*\(\)$//' || true)"
# Each command that may load a file or set a variable to one, as code (quoted
# text, comments and heredoc bodies blanked, by the joiner's scan: a script a
# test writes and runs loads nothing into it) and as written, a continued line
# joined to the next; one pass over every file.
srcs="$(awk "${_ZB_SHELL_JOIN_AWK%%FNR == 1 *}"'
FNR == 1 { depth = 0; ctx[0] = "N"; par[0] = 0; hd = ""; b = ""; bc = "" }
{
    raw = $0
    if (hd != "") { x = raw; if (hd_tabs) sub(/^\t+/, "", x); if (x == hd) hd = ""; next }
    # A line with nothing quoted, no comment and no $( ) is its own code.
    wasq = (ctx[depth] ~ /^[SAD]$/); code = (!wasq && depth == 0 && raw !~ /[\047"\\#()]/) ? raw : scan(raw)
    if (!wasq && match(code, /<<-?/) && substr(code, RSTART, 3) != "<<<") {
        h = substr(raw, RSTART); hd_tabs = (h ~ /^<<-/)
        sub(/^<<-?[ \t]*/, "", h); gsub(/[\047"]/, "", h); sub(/[^A-Za-z0-9_].*$/, "", h)
        if (h ~ /^[A-Za-z_]/) hd = h
    }
    l = b substr(raw, 1, length(code)); c = bc code
    if (ctx[depth] ~ /^[NC]$/ && c ~ /\\$/) { b = substr(l, 1, length(c) - 1) " "; bc = substr(c, 1, length(c) - 1) " "; next }
    b = ""; bc = ""
    if (c ~ /(source|[.]|eval)[ \t]|[A-Za-z0-9_]=|for[ \t]/) print FILENAME ":" c "\001" l
}' "${files[@]}" "${prod[@]}" 2>/dev/null || true)"
allow=""
[[ -f "$ROOT/config/test-fake-wrappers.txt" ]] && allow="$(/usr/bin/grep -vE '^[[:space:]]*(#|$)' "$ROOT/config/test-fake-wrappers.txt" || true)"

# One stream into awk: the marks (M), the mocks (K), every production file (P)
# and test file (Q), what each file sources (S), our functions with their
# files (F), the allowed wrappers (A), then the code (C).
findings="$(awk '
BEGIN { P = "(^|[;&|(`!{]|[$][(]|(then|do|else|command|exec|if|while|until|time|xargs|env)[ \t])[ \t]*"
        # A source: the word source, or a . where a command starts.
        SRC = "((^|[;&|{(\"\047 \t])source|(^|[;&|{(!]|(then|do|else|if|command|time)[ \t])[ \t]*[.])[ \t]"
}
function at(c, w) { return match(c, P w "([ \t;|&)]|$)") }
function bad(f, l, why) { printf "%s|%s|%s\n", f, l, why }
# #2630: not a fake — a define-if-missing guard, `declare -F <f> [redirs] ||`
# right before the definition; or a spy, whose body (the rest of the line after
# the definition) calls a copy of the original: a command named with orig or
# real as a part of it (<f>_orig, _orig_<f>, _real_<f>, _m12_orig_<f>, _yg_real).
# A spy whose body is on the lines below stays in the baseline.
# A name is read as text: of the characters the name in a definition may hold
# ([A-Za-z0-9_:.-]) only . means something in a pattern.
function lit(n) { gsub(/[.]/, "[.]", n); return n }
# #2881: the file a source names, as the end of a repository path: the first
# run of path characters in its words ending .sh, after the name of a variable,
# with ../ and ./ dropped (so "$(cd …; pwd)/scripts/lib/x.sh" and
# "$R/scripts/lib/x.sh" name scripts/lib/x.sh); "=<name>" for a file held in a
# variable, read from what the file sets it to; "dir:<folder>/" for each file
# of a folder by a name in a variable ("$D/prov/$p.sh"); "*" when the path
# cannot be read, which in a test loads every file, as does a path that names
# no file the lint knows (in our code: a file chosen when it runs, none the
# test names). "" when the words name
# nothing: their first word is not quoted, an expansion, a path from / . or ~,
# or a .sh name outside quotes (prose, "source of truth"; a name in a message,
# "source x.sh first"), or that word (to its closing quote) holds no expansion
# and no .sh name (a template, "source \"%s\"").
function tail_(a,   t, s0, pre) {
    if (!match(a, /[A-Za-z0-9_.\/-]*[.]sh/)) return "*"
    t = substr(a, RSTART, RLENGTH); s0 = RSTART
    if (s0 > 1 && substr(a, s0 - 1, 1) == "$") {
        if (index(t, "/")) t = substr(t, index(t, "/"))
        else {
            # The name of the file a variable, its folder written out: each file there.
            pre = substr(a, 1, s0 - 2)
            if (!match(pre, /[A-Za-z0-9_.\/-]*\/$/)) return "*"
            t = substr(pre, RSTART, RLENGTH)
            if (RSTART > 1 && substr(pre, RSTART - 1, 1) == "$") t = substr(t, index(t, "/"))
            sub(/.*[.][.]\//, "", t); sub(/^(\.?\/)+/, "", t)
            return (t == "") ? "*" : "dir:" t
        }
    }
    sub(/.*[.][.]\//, "", t); sub(/^(\.?\/)+/, "", t)
    return (t == "") ? "*" : t
}
function sfx(a,   v, w, q) {
    sub(/^[ \t]*(--[ \t]+)?/, "", a)
    if (a !~ /^([\047"$]|<[(]|~?[.]?[.]?\/)/) return (a ~ /^[A-Za-z0-9_.\/-]+[.]sh([ \t;|&)]|$)/) ? tail_(a) : ""
    w = a; if (w ~ /^["\047]/) { q = substr(w, 1, 1); w = substr(w, 2); sub(q ".*", "", w) } else sub(/[ \t].*/, "", w)
    if (w !~ /[$]|<[(]|[.]sh/) return ""
    if (match(a, /^"?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?"?([ \t;|&)]|$)/)) { v = a; sub(/^"?[$][{]?/, "", v); sub(/[^A-Za-z0-9_].*$/, "", v); return "=" v }
    return tail_(a)
}
function res(x,   p, out, d, dp) {
    if (x in resv) return resv[x]
    out = ""
    if (x ~ /^dir:/) {
        d = substr(x, 5)
        for (p in known) { dp = p; sub(/[^\/]*$/, "", dp); if (dp == d || (length(dp) > length(d) && substr(dp, length(dp) - length(d)) == "/" d)) out = out SUBSEP p }
        resv[x] = out; return out
    }
    for (p in known) if (p == x || (length(p) > length(x) && substr(p, length(p) - length(x)) == "/" x)) out = out SUBSEP p
    resv[x] = out; return out
}
# The files f loads, once per file: what it sources, and what those source.
function closure(f,   q, h, t, cur, k, x, m, parts, j, nv, vals, vi) {
    if (f in closed) return
    closed[f] = 1; q[1] = f; h = 1; t = 1
    while (h <= t) {
        cur = q[h++]
        for (k = 1; k <= ns[cur]; k++) {
            x = sx[cur, k]
            # A file held in a variable: each file the variable is set to there.
            if (x ~ /^=/) x = ((cur SUBSEP substr(x, 2)) in asg) ? substr(asg[cur, substr(x, 2)], 2) : "*"
            nv = split(x, vals, SUBSEP)
            for (vi = 1; vi <= nv; vi++) {
                m = (vals[vi] == "*") ? 0 : split(res(vals[vi]), parts, SUBSEP)
                # A path it cannot read, or that names no file it knows: in a test
                # or its helper, every file; in our code, a file chosen when it
                # runs (the files of a stage), none the test names.
                if (m < 2) { if (cur in istest) loadsall[f] = 1; continue }
                for (j = 2; j <= m; j++) if (!((f, parts[j]) in loaded)) { loaded[f, parts[j]] = 1; q[++t] = parts[j] }
            }
        }
    }
}
function loadsdef(f, n,   m, parts, j) {
    closure(f)
    if (loadsall[f]) return 1
    m = split(deff[n], parts, SUBSEP)
    for (j = 2; j <= m; j++) if ((f, parts[j]) in loaded) return 1
    return 0
}
# A definition in f replaces ours when f loads ours, or when a test file that
# loads f loads ours too (a stub in a helper, sourced beside the real code).
function loads(f, n,   t) {
    if (loadsdef(f, n)) return 1
    # A test file loads no other test file. A helper f is flagged too when any
    # file in the test folders (a test or a helper) loads both f and the definer.
    if (f ~ /-test[.]sh$/) return 0
    for (t in istest) if (t != f) { closure(t); if ((loadsall[t] || ((t, f) in loaded)) && loadsdef(t, n)) return 1 }
    return 0
}
function guarded(before, n) {
    gsub(/[0-9]*>&[0-9-]+/, "", before); gsub(/&>>?/, ">", before)
    return match(before, "declare[ \t]+-F[ \t]+" lit(n) "([ \t]+[^|&;]*)?[ \t]*[|][|][ \t]*$")
}
# A copy is called where the lint reads any command (P): not read as ${…} or
# in (( … )), nor set (a name followed by =, += or [ is a variable).
function spybody(after, n,   id, p) {
    p = ""
    while (match(after, /[A-Za-z_][A-Za-z0-9_]*/)) {
        id = substr(after, RSTART, RLENGTH); p = p substr(after, 1, RSTART - 1); after = substr(after, RSTART + RLENGTH)
        if (id != n && id ~ /(^|_)(orig|real)(_|$)/ && p !~ /[$][{]$/ && p !~ /[(][(][^)]*$/ && after !~ /^([+]?=|[[])/ && match(p, P "$")) return 1
        p = p id
    }
    return 0
}
{ tag = substr($0, 1, 1); $0 = substr($0, 3) }
tag == "M" {
    f = $0; sub(/:.*/, "", f); r = substr($0, length(f) + 2); l = r; sub(/:.*/, "", l)
    reason = r; sub(/.*determinism-ok:[ \t]*/, "", reason)
    mark[f ":" l] = (reason ~ /[^ \t]/) ? "ok" : "bare"; next
}
tag == "P" { known[$0] = 1; next }
tag == "Q" { known[$0] = 1; istest[$0] = 1; next }
# Each source on a line, its words read up to the next one; a comment line is none.
tag == "S" {
    # The command as code (c) finds each word; its text as written (t), at the
    # same place, gives what follows it.
    i = index($0, ":"); sf = substr($0, 1, i - 1); t = substr($0, i + 1)
    i = index(t, "\001"); c = substr(t, 1, i - 1); t = substr(t, i + 1)
    # Code run with eval loads each file its line names (copied out of it, or a
    # source held in a string); naming none, what the one variable it runs holds.
    # A path it cannot read stays: in a test, that loads every file.
    if (match(c, /(^|[;&|{( \t])eval[ \t]/)) {
        e = substr(t, RSTART + RLENGTH); u = e; np = 0
        while (match(u, /[A-Za-z0-9_.\/-]*[.]sh/)) { s0 = RSTART; l0 = RLENGTH; a = tail_(substr(u, s0 > 1 ? s0 - 1 : 1)); u = substr(u, s0 + l0); np++; ns[sf]++; sx[sf, ns[sf]] = a }
        if (!np && match(e, /^[ \t]*"?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?"?([ \t;|&)]|$)/)) { v = substr(e, RSTART, RLENGTH); sub(/^[ \t]*"?[$][{]?/, "", v); sub(/[^A-Za-z0-9_].*$/, "", v); ns[sf]++; sx[sf, ns[sf]] = "=" v }
    }
    # A variable set to a .sh path, or a for list of them: kept, each value,
    # for a source of "$<name>" in this file.
    u = c; o = 0
    while (match(u, /(^|[;&|{( \t])[A-Za-z_][A-Za-z0-9_]*=/)) {
        v = substr(u, RSTART, RLENGTH); sub(/^[;&|{( \t]/, "", v); sub(/=$/, "", v)
        o += RSTART + RLENGTH - 1; u = substr(u, RSTART + RLENGTH)
        w = substr(t, o + 1)
        if (w ~ /^[^ \t;]*[.]sh|^"[$][({]/ && (a = tail_(w)) != "*") asg[sf, v] = asg[sf, v] SUBSEP a
    }
    if (match(c, /(^|[;&|{( \t])for[ \t]+[A-Za-z_][A-Za-z0-9_]*[ \t]+in[ \t]/)) {
        u = substr(t, RSTART + RLENGTH); v = substr(t, RSTART, RLENGTH); sub(/^.*for[ \t]+/, "", v); sub(/[ \t].*/, "", v)
        sub(/;[ \t]*do([ \t].*)?$/, "", u)
        while (match(u, /[^ \t]+/)) { a = substr(u, RSTART, RLENGTH); u = substr(u, RSTART + RLENGTH); if (a ~ /[.]sh/ && (a = tail_(a)) != "*") asg[sf, v] = asg[sf, v] SUBSEP a }
    }
    o = 0
    while (match(c, SRC)) {
        o += RSTART + RLENGTH - 1; c = substr(c, RSTART + RLENGTH); a = substr(t, o + 1)
        if (match(c, SRC)) a = substr(a, 1, RSTART - 1)
        a = sfx(a); if (a != "") { ns[sf]++; sx[sf, ns[sf]] = a }
    }
    next
}
tag == "F" { i = index($0, "|"); n = substr($0, i + 1); ownf[n] = 1; deff[n] = deff[n] SUBSEP substr($0, 1, i - 1); next }
tag == "A" { allowf[$0] = 1; next }
tag == "N" { i = index($0, ":"); r = substr($0, i + 1); j = index(r, ":"); clr[substr($0, 1, i - 1) ":" substr(r, 1, j - 1)] = 1; next }
tag == "E" { i = index($0, ":"); r = substr($0, i + 1); j = index(r, ":"); keep[substr($0, 1, i - 1) ":" substr(r, 1, j - 1)] = 1; next }
tag == "K" {
    f = $0; sub(/:.*/, "", f); t = substr($0, length(f) + 2)
    if (t ~ /install_envelope_mock_claude/) { mocked[f, "claude"] = 1; next }
    if (match(t, /(gh|claude|curl|wget)[^a-z]*$/)) { c = substr(t, RSTART); sub(/[^a-z].*/, "", c); mocked[f, c] = 1 }
    next
}
{
    i = index($0, ":"); f = substr($0, 1, i - 1); r = substr($0, i + 1)
    j = index(r, ":"); l = substr(r, 1, j - 1); c = substr(r, j + 1)
    if (f != pf) { left = 0; pf = f }
    if (mark[f ":" l] == "bare") bad(f, l, "mark|a determinism-ok mark needs its reason")
    if (c !~ /[^ \t]/) next
    if (mark[f ":" l] != "ok" && at(c, "(/[A-Za-z0-9_./-]*/)?(gh|claude|curl|wget)")) {
        s = substr(c, RSTART, RLENGTH); sub(/[ \t;|&)]$/, "", s); sub(/^.*[ \t;&|(`!{]/, "", s)
        abs = (s ~ /^\//); cmd = s; sub(/.*\//, "", cmd); sub(/[^a-z].*/, "", cmd)
        if (abs) bad(f, l, "remote|calls " cmd " by its path, past any mock")
        else if (!mocked[f, cmd]) bad(f, l, "remote|calls " cmd " with no mock in the file")
    }
    if (mark[f ":" l] != "ok") {
        d = c; pre = ""
        while (match(d, /(^|[;&|(!{ \t])(function[ \t]+)?[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*[(][)]/)) {
            n = substr(d, RSTART, RLENGTH); bef = pre substr(d, 1, RSTART); aft = substr(d, RSTART + RLENGTH)
            pre = pre substr(d, 1, RSTART + RLENGTH - 1); d = aft
            sub(/^[;&|(!{ \t]/, "", n); sub(/^function[ \t]+/, "", n); sub(/[ \t]*[(][)]$/, "", n)
            if (ownf[n] && !allowf[n] && !guarded(bef, n) && !spybody(aft, n) && loads(f, n)) { bad(f, l, "own-code|replaces " n ", which our own code defines, with a stand-in"); break }
        }
        if (match(c, /(^|[;&|(!{ \t])function[ \t]+[A-Za-z_][A-Za-z0-9_:.-]*[ \t]*[{]/)) {
            n = substr(c, RSTART, RLENGTH); bef = substr(c, 1, RSTART); aft = substr(c, RSTART + RLENGTH)
            sub(/^.*function[ \t]+/, "", n); sub(/[ \t]*[{]$/, "", n)
            if (ownf[n] && !allowf[n] && !guarded(bef, n) && !spybody(aft, n) && loads(f, n)) bad(f, l, "own-code|replaces " n ", which our own code defines, with a stand-in")
        }
    }
    if (mark[f ":" l] != "ok" && c ~ /([$][{]?SECONDS([^A-Za-z0-9_]|$)|[(][(]([^)]*[^A-Za-z0-9_)])?SECONDS([^A-Za-z0-9_]|$)|date([ \t]+-[A-Za-z]+)*[ \t]+["'"'"']?[+]%s)/) bad(f, l, "clock|reads the clock to time something")
    d = c; gsub(/kill[ \t]+(-0|-s[ \t]+0)([ \t;]|$)/, " ", d)
    if (mark[f ":" l] != "ok" && !(f in sig) && at(d, "kill")) sig[f] = l
    if (c ~ /(^|[^A-Za-z0-9_])wait_for_exit([^A-Za-z0-9_]|$)/) waited[f] = 1
    loop = (c ~ /(^|[;&| \t])done([ \t;|&)]|$)/)
    if (left > 0) {
        if (loop) left = 0
        else if (at(c, "kill") && c !~ /kill[ \t]+(-0|-s[ \t]+0)([ \t]|$)/) {
            if (mark[f ":" l] != "ok" && mark[f ":" sl] != "ok") bad(f, sl, "sleep-kill|a signal timed by a sleep")
            left = 0
        } else left--
    }
    # The line runs it (its code, not a comment or a heredoc): the name, or the command, is there unquoted.
    if (mark[f ":" l] != "ok" && clr[f ":" l] && !keep[f ":" l] && c ~ /_ZB_TEST_NO_CLOCK|unset|export|declare|env/) bad(f, l, "clockfree|takes the test off the runner'"'"'s clock-free mode, so a limit runs out on the clock; fire it instead (zb_test_run_firing)")
    if (at(c, "sleep")) {
        t = c; sub(/[ \t]+$/, "", t)
        rest = substr(c, RSTART + RLENGTH)
        if (loop || c ~ /(^|[ \t;])(while|until|for)[ \t]/ || rest ~ /(^|[^&>])&([^&>]|$)/) next
        if (at(rest, "kill") && rest !~ /kill[ \t]+(-0|-s[ \t]+0)([ \t]|$)/) {
            if (mark[f ":" l] != "ok") bad(f, l, "sleep-kill|a signal timed by a sleep")
        } else { left = 3; sl = l }
    }
}
END { for (f in sig) if (!(f in waited)) bad(f, sig[f], "unwaited|signals a process and never waits for it with wait_for_exit") }' < <(
    [[ -n "$marks" ]] && sed 's/^/M /' <<< "$marks"
    [[ -n "$mocks" ]] && sed 's/^/K /' <<< "$mocks"
    [[ -n "$clears" ]] && sed 's/^/N /' <<< "$clears"
    [[ -n "$envkeep" ]] && sed 's/^/E /' <<< "$envkeep"
    (( ${#prod[@]} > 0 )) && printf 'P %s\n' "${prod[@]}"
    printf 'Q %s\n' "${files[@]}"
    [[ -n "$srcs" ]] && sed 's/^/S /' <<< "$srcs"
    [[ -n "$own" ]] && sed 's/^/F /' <<< "$own"
    [[ -n "$allow" ]] && sed 's/^/A /' <<< "$allow"
    zb_shell_code_named "${files[@]}" | sed 's/^/C /'))"

# Each finding is keyed by its kind, file and line text, so the baseline does
# not move when lines do.
declare -A listed=()
if [[ -f "$BASELINE" ]]; then
    while IFS= read -r _b || [[ -n "$_b" ]]; do
        [[ -z "${_b//[[:space:]]/}" || "$_b" == \#* ]] && continue
        listed["$_b"]=$(( ${listed["$_b"]:-0} + 1 ))
    done < "$BASELINE"
fi

out=""
while IFS='|' read -r f l kind why; do
    [[ -n "$f" ]] || continue
    _text="$(sed -n "${l}p" "$f")"
    _text="${_text#"${_text%%[![:space:]]*}"}"; _text="${_text%"${_text##*[![:space:]]}"}"
    key="$kind|$f|$_text"
    if [[ "${listed["$key"]:-0}" -gt 0 ]]; then
        listed["$key"]=$(( listed["$key"] - 1 )); continue
    fi
    out+="$f:$l: $why: $_text"$'\n'
done <<< "$findings"
for key in "${!listed[@]}"; do
    (( listed["$key"] > 0 )) && out+="config/test-determinism-baseline.txt: $key — no longer found; remove the entry"$'\n'
done

if [[ -n "$out" ]]; then
    printf '%s' "$out" >&2
    echo "lint-test-determinism: mock the remote service (mock_binary <cmd>), wait for a marker the process writes before signalling it, and for the whole run with wait_for_exit after; a line that must stay may be marked '# determinism-ok: <reason>' (ADR-012)" >&2
    exit 1
fi
exit 0
