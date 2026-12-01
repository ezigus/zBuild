#!/usr/bin/env bash
# scripts/lib/lint-test-durations.sh — tests/test-durations.tsv lists every test
# file the suite runs, and no other (#2674, ADR-065).
#
# scripts/run-tests.sh starts a tier's pool longest-first by that file, and a
# file with no recorded time starts first: a file missing from it jumps ahead
# of the known slow ones, and an entry for a gone file is dead weight. The
# suite runs tests/{unit,integration,e2e,golden}/*-test.sh (one level) and
# every *-test.sh under a plugin's tests/ folder, found on disk with find; the
# lint finds them the same way, so an ignored file or one in a nested
# repository counts as it does for the suite. It fails a
# test file with no line, a line for anything else, a line that is not
# `<seconds>TAB<path>` (or `new` for the seconds), and a path listed twice — and names the command that
# rebuilds the file from a full run. Every line printed starts with the lint's
# name and holds no ASCII control character (a byte of the 8-bit control range
# is shown as it is: GitHub's log does not act on one).
#
# Usage: bash scripts/lib/lint-test-durations.sh [repo_root]
# Exit:  0 clean; 1 the file is out of date or malformed, or a folder could not be read.
set -euo pipefail

_LTD_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
ROOT="${1:-$(cd "$_LTD_HERE/../.." && pwd)}"
_TSV="tests/test-durations.tsv"
# The timing log is only appended to, and a shared path could be emptied by
# another rebuild: the rebuild starts a new, empty log of its own.
# shellcheck disable=SC2016  # the command is printed for a person to run
_REBUILD='L="$(mktemp)"; ZBUILD_TEST_TIMING_FILE="$L" npm test; bash scripts/lib/test-durations.sh "$L"'
# A time is whole or decimal seconds (at most 8 digits: the runner sorts a
# file with no time at 999999999, and a bigger number would start ahead of it),
# or `new`: test-author's mark for a test
# file it added before the test stage has timed it (the runner reads it as no
# recorded time, so the file starts first).
_LINE_RE=$'^([0-9]{1,8}([.][0-9]+)?|new)\t([^\t[:cntrl:]]+)$'

_ltd_say() { printf 'lint-test-durations: %s\n' "${1//[[:cntrl:]]/?}" >&2; }
# Problems are kept and printed after the rebuild command, so a reader that
# keeps only the first lines still sees how to fix them.
_probs=()
_ltd_fail() { _probs+=("$1"); }

if [[ ! -d "$ROOT" ]]; then
    _ltd_say "$ROOT is not a folder"
    exit 1
fi

# The test files, found as scripts/run-tests.sh (run_tier) finds them. find's
# rc comes back as the last record, so a folder it cannot read fails the lint;
# its message is read by running it again.
_finds() {
    local _t
    for _t in unit integration e2e golden; do
        [[ ! -d "tests/$_t" ]] || find "tests/$_t" -maxdepth 1 -name '*-test.sh' -print0 || return
    done
    [[ ! -d plugins ]] || find plugins -path '*/tests/*-test.sh' -print0
}
_recs=()
# The subshell inherits set -e: find's failure is caught with ||, so the rc
# record is always written.
mapfile -d '' -t _recs < <(_frc=0; { cd "$ROOT" && _finds 2>/dev/null; } || _frc=$?; printf 'rc=%s\0' "$_frc")
_rc="${_recs[-1]#rc=}"; unset '_recs[-1]'
if [[ "$_rc" != 0 ]]; then
    _ltd_say "finding the test files failed (rc=$_rc):"
    while IFS= read -r _m; do _ltd_say "  $_m"; done < <(cd "$ROOT" && _finds 2>&1 >/dev/null || true)
    exit 1
fi
declare -A _test=() _seen=()
_order=()
for _p in "${_recs[@]}"; do
    [[ -z "${_test[$_p]+x}" ]] || continue
    _test["$_p"]=1; _order+=("$_p")
done

if [[ ! -f "$ROOT/$_TSV" ]]; then
    _ltd_say "$_TSV is missing. Rebuild it from a full run: $_REBUILD"
    exit 1
fi

if [[ ! -r "$ROOT/$_TSV" ]]; then
    _ltd_say "cannot read $_TSV"
    exit 1
fi
# The runner does not read a last line with no newline after it.
if [[ -s "$ROOT/$_TSV" && "$(tail -c 1 "$ROOT/$_TSV")" != "" ]]; then
    _ltd_fail "$_TSV does not end with a newline: the runner does not read its last line"
fi

_n=0
while IFS= read -r _l || [[ -n "$_l" ]]; do
    _n=$((_n + 1))
    if [[ ! "$_l" =~ $_LINE_RE ]]; then
        _ltd_fail "$_TSV line $_n is not <seconds>TAB<path>: $_l"
        continue
    fi
    _p="${BASH_REMATCH[3]}"
    if [[ -n "${_seen[$_p]+x}" ]]; then
        _ltd_fail "$_TSV line $_n lists $_p again (first on line ${_seen[$_p]})"
        continue
    fi
    _seen["$_p"]="$_n"
    if [[ -z "${_test[$_p]+x}" ]]; then
        if [[ -e "$ROOT/$_p" ]]; then
            _ltd_fail "$_TSV line $_n lists $_p, which is not a test file the suite runs"
        else
            _ltd_fail "$_TSV line $_n lists $_p, which no longer exists"
        fi
    fi
done < "$ROOT/$_TSV"

for _p in "${_order[@]}"; do
    [[ -n "${_seen[$_p]+x}" ]] || _ltd_fail "$_p is a test file with no line in $_TSV"
done

if (( ${#_probs[@]} )); then
    _ltd_say "Rebuild $_TSV from a full run, in the change that adds or deletes a test file: $_REBUILD -- or, for a test file not yet timed, add the line new<TAB><path>"
    for _m in "${_probs[@]}"; do _ltd_say "$_m"; done
    exit 1
fi
exit 0
