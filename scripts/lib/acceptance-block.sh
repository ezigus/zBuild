#!/usr/bin/env bash
# The acceptance contract: the id pattern every reader matches, and the loads of
# the readers of the contract's records — design's (its SPECs, steps, wiring)
# and intake's (its requirements, limits), each its stage's own (#2678;
# ADR-069, ADR-077; decided with the user 2026-12-07).
#
# This file is source-only (a pure function, never executed directly), so it
# deliberately does NOT `set -euo pipefail` at top level: doing so mutates the
# shell options of any caller that sources it (e.g. plugins/agent/design),
# altering their control flow. This matches the no-side-effect-on-source
# convention of the sibling core/ and scripts/lib/ libraries.
#
# #2525: split, so no file is over 500 lines — acceptance-run.sh,
# acceptance-testfiles.sh and acceptance-judge.sh, sourced at the end.
#
# Every `source` here records a failed load in _ZBUILD_CONTRACT_LOAD_ERRORS
# rather than swallowing it; the gates fail on a non-empty list (#1752).

[[ -n "${_ACCEPTANCE_BLOCK_LOADED:-}" ]] && return 0
_ACCEPTANCE_BLOCK_LOADED=1
# shellcheck source=record-jq.sh
source "${BASH_SOURCE[0]%/*}/record-jq.sh"

# A SPEC's id (#2462, ADR-069 §3): its stage's two-letter prefix and a code of
# 3 or 4 capital letters or digits that describes it, starting with a letter, a
# dash, and a number — DSFSTG-1 (#2482). The old `SPEC-<n>` and the ids from
# before the prefix (FSTG-1) are ids of this shape, so earlier issues' ids and
# tags still read. Every reader matches ids with this one pattern. No interval:
# awk reads it too, and mawk does not read every interval.
_ACCEPTANCE_ID_ERE='[A-Z][A-Z0-9][A-Z0-9][A-Z0-9]?[A-Z0-9]?[A-Z0-9]?-[0-9]+'
# The shared timeout helper (#1752), loaded as a same-directory
# `source "$DIR/<file>.sh"` line so _runner_contract_lib_closure lists it too.
# Its own folder, from its own path: no subshell (ADR-065); it is used only to
# source its neighbours, while it loads.
_ACCEPTANCE_BLOCK_DIR="${BASH_SOURCE[0]%/*}"
[[ "$_ACCEPTANCE_BLOCK_DIR" == "${BASH_SOURCE[0]}" ]] && _ACCEPTANCE_BLOCK_DIR="."
# shellcheck source=./timeout-cmd.sh
source "$_ACCEPTANCE_BLOCK_DIR/timeout-cmd.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" timeout-cmd.sh"
# The repository's test folders, where a SPEC's test is found by its tag (#2508).
# shellcheck source=./test-paths.sh
source "$_ACCEPTANCE_BLOCK_DIR/test-paths.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" test-paths.sh"

# #2010: zbuild_engine_tmpdir names where engine code writes temp files (the
# run memo, #2110). Lazy-sourced, same pattern acceptance-reachability.sh uses:
# this file is sourced from several entry points and cannot assume helpers.sh
# arrived first. helpers.sh sources only compat.sh, so there is no cycle.
if ! declare -F zbuild_engine_tmpdir >/dev/null 2>&1; then
    # shellcheck source=./helpers.sh
    source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)/helpers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" helpers.sh"
fi

# The readers of the contract's records are their stages' own, handed on by
# the engine (zb_reader_load; decided with the user 2026-12-07): design's SPECs,
# steps and wiring, intake's requirements and limits.
# shellcheck source=./stage-readers.sh
source "$_ACCEPTANCE_BLOCK_DIR/stage-readers.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" stage-readers.sh"
zb_reader_load design-part || _ZBUILD_CONTRACT_LOAD_ERRORS+=" design-reader"
zb_reader_load requirement || _ZBUILD_CONTRACT_LOAD_ERRORS+=" intake-reader"

# #2525: the rest of the acceptance-block readers, split by what each does so
# no file passes 500 lines. Same-directory lines, so _runner_contract_lib_closure
# lists them too.
# A SPEC's tests run with the repository's own commands (ADR-078 §5), in a
# scrubbed shell (#1644).
# shellcheck source=./repo-tests.sh
source "$_ACCEPTANCE_BLOCK_DIR/repo-tests.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" repo-tests.sh"
# shellcheck source=./env-scrub.sh
source "$_ACCEPTANCE_BLOCK_DIR/env-scrub.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" env-scrub.sh"
# shellcheck source=./acceptance-run.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-run.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-run.sh"
# shellcheck source=./acceptance-testfiles.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-testfiles.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-testfiles.sh"
# shellcheck source=./acceptance-judge.sh
source "$_ACCEPTANCE_BLOCK_DIR/acceptance-judge.sh" || _ZBUILD_CONTRACT_LOAD_ERRORS+=" acceptance-judge.sh"
