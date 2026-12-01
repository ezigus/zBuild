#!/usr/bin/env bash
# scripts/lib/lint-test-durations.sh — tests/test-durations.tsv lists every test
# file the suite runs, and no other (#2674, ADR-065).
#
# scripts/run-tests.sh starts a tier's pool longest-first by that file, and a
# file with no recorded time starts first: a file missing from it jumps ahead
# of the known slow ones, and an entry for a gone file is dead weight. The
# suite runs tests/{unit,integration,e2e,golden}/*-test.sh (one level) and
# every *-test.sh under a plugin's tests/ folder; the lint asks for exactly
# those that exist on disk, tracked or untracked and not ignored. It fails a
# test file with no line, a line for anything else, a line that is not
# `<seconds>TAB<path>`, and a path listed twice — and names the command that
# rebuilds the file from a full run. Every line printed starts with the lint's
# name and holds no control character.
#
# Usage: bash scripts/lib/lint-test-durations.sh [repo_root]
# Exit:  0 clean; 1 the file is out of date or malformed, or git failed.
set -euo pipefail

_LTD_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
ROOT="${1:-$(cd "$_LTD_HERE/../.." && pwd)}"
_TSV="tests/test-durations.tsv"
_REBUILD="ZBUILD_TEST_TIMING_FILE=/tmp/zbuild-timing.log npm test; bash scripts/lib/test-durations.sh /tmp/zbuild-timing.log"
_RUN_RE='^(tests/(unit|integration|e2e|golden)/[^/]+-test\.sh|plugins/(.*/)?tests/.*-test\.sh)$'
_LINE_RE=$'^[0-9]+([.][0-9]+)?\t([^\t]+)$'
_bad=0

_ltd_say() { printf 'lint-test-durations: %s\n' "${1//[[:cntrl:]]/?}" >&2; }
_ltd_fail() { _ltd_say "$1"; _bad=1; }

# The test files on disk, by git (tracked, then untracked and not ignored). Its
# rc comes back as the last record, so a failing git fails the lint.
_recs=()
mapfile -d '' -t _recs < <(git -c core.quotePath=false -C "$ROOT" ls-files -z --cached --others \
    --exclude-standard -- tests plugins 2>&1; printf 'rc=%s\0' "$?")
_rc="${_recs[-1]#rc=}"; unset '_recs[-1]'
if [[ "$_rc" != 0 ]]; then
    _ltd_say "git ls-files failed (rc=$_rc):"
    for _m in "${_recs[@]}"; do _ltd_say "  $_m"; done
    exit 1
fi
declare -A _test=() _seen=()
_order=()
for _p in "${_recs[@]}"; do
    [[ "$_p" =~ $_RUN_RE && -f "$ROOT/$_p" && -z "${_test[$_p]+x}" ]] || continue
    _test["$_p"]=1; _order+=("$_p")
done

if [[ ! -f "$ROOT/$_TSV" ]]; then
    _ltd_fail "$_TSV is missing. Rebuild it from a full run: $_REBUILD"
    exit 1
fi

_n=0
while IFS= read -r _l || [[ -n "$_l" ]]; do
    _n=$((_n + 1))
    if [[ ! "$_l" =~ $_LINE_RE ]]; then
        _ltd_fail "$_TSV line $_n is not <seconds>TAB<path>: $_l"
        continue
    fi
    _p="${BASH_REMATCH[2]}"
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

if (( _bad )); then
    _ltd_say "Rebuild $_TSV from a full run, in the change that adds or deletes a test file: $_REBUILD"
    exit 1
fi
exit 0
