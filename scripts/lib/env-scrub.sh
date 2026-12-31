#!/usr/bin/env bash
# scripts/lib/env-scrub.sh — fresh-user-shell env scrub helper (ADR-058, #671)
#
# Provides _zbuild_make_fresh_shell — the single semantic contract used at
# every fresh-user-shell spawn site (per ADR-058). Replaces the per-variable
# `unset ZBUILD_STAGE_IO_FD && exec 3>&-` ritual that Wave 11A (#645) and
# Wave 11C (#647) shipped as tactical fixes; those tactical fixes did not
# generalize across new ZBUILD_* variables (Wave 13 dogfood discovered
# ZBUILD_RUN_ID + ZBUILD_EVENTS_JSONL leaks triggering the router's C6
# precondition refusal). The wildcard scrub here strictly supersets the
# narrow scrubs — every variable they touched is included.
#
# Sourced library: no set -euo pipefail (would mutate caller options).

[[ -n "${_ZBUILD_ENV_SCRUB_LOADED:-}" ]] && return 0
_ZBUILD_ENV_SCRUB_LOADED=1

# _zbuild_make_fresh_shell
#
# Preamble call for subshells that should look like a fresh user terminal
# (per ADR-058 fresh-user-shell class). Scrubs all runner-internal env vars
# in the current shell — both ZBUILD_*-prefixed (session/runner state) and
# _TPL_*-prefixed (template per-stage state exported by load_template,
# added Wave 15-I / #683) — and closes the runner's stage-io fd 3 (opened
# by runner via `exec 3>&2`).
#
# Preserves: PATH, HOME, USER, SHELL, TERM, TMPDIR and any other non-
# (ZBUILD_|_TPL_) parent env vars — the user-shell vars the spawned process
# legitimately needs.
#
# Why wildcard scrub instead of per-var unsets:
#   #645/Wave 11A unset only ZBUILD_STAGE_IO_FD and missed ZBUILD_RUN_ID
#   + ZBUILD_EVENTS_JSONL. The router's C6 precondition reads those and
#   refuses to spawn claude when they leak. Per-var scrub doesn't generalize.
#
# Wave 15-I (#683): _TPL_* namespace added to the scrub. core/pipeline/template.sh
# `load_template` EXPORTS per-stage settings as `_TPL_STAGE_*_<safe_id>` env vars
# (router timeouts, io destinations, roles, strategy). Pre-Wave 15-I those env
# vars survived `npm test` fork boundary and contaminated integration tests
# running under the pipeline test stage:
#   - tests/integration/test-plugin-fresh-shell-test.sh saw a leaked
#     _TPL_STAGE_IO_DESTS_test=file,stdout → stage_io_begin emitted a banner
#     to the test's mock fd 3 sentinel → assertion "sentinel empty" failed.
#   - tests/integration/core-router-route-test.sh Tr-5 saw a leaked
#     _TPL_STAGE_ROUTER_TIMEOUT_plan=300 → _route_resolve_timeout returned 300
#     instead of expected 450 (env value), because template_stage_router_timeout
#     plan returned the leaked value instead of empty-fallthrough.
# Both tests passed in direct `bash <test>` runs (no parent runner → no leak)
# but failed in pipeline dogfoods. The scrub is the right boundary: _TPL_* is
# runner-internal template state and must not survive into fresh-user-shell.
_zbuild_make_fresh_shell() {
    # Clear shell options that a fresh user shell would not have inherited.
    # The runner sets `set -euo pipefail` at the top of its scripts; that
    # leaks into $(...) subshells. A real user terminal runs `npm test`
    # (or `claude`) without -e / -u / -o pipefail. Restore that posture so
    # the spawned process sees the same option set the user would. Without
    # this, any unbound non-ZBUILD_* var or any nonzero-rc command in a
    # spawned wrapper script kills the subshell before the real spawn.
    set +e +u +o pipefail 2>/dev/null || true
    # ADR-058 C10: pin TMPDIR from the ZBUILD_* values that are still visible,
    # BEFORE the loop below wipes them. After the wipe the child cannot derive
    # its own scratch, and TMPDIR is the one variable this scrub preserves — so
    # it is the only channel by which an in-bounds temp can reach a spawned
    # model. Left alone, the child resolves ${TMPDIR:-/tmp} to /tmp on every
    # Linux runner, which is a watched root; C9's measured evidence
    # (stage=intake path=/tmp/zb-route-redact-out.*) is that exact shape.
    #
    # Resolved inline rather than by sourcing helpers.sh: this file is inside
    # the transitive closure of _RUNNER_CONTRACT_LIB_ENTRYPOINTS
    # (core/pipeline/runner.sh), and a new `source` here grows the snapshot set
    # that runner-contract-lib-seam-test.sh pins.
    #
    # Fail-open in both directions: no job folder, or an uncreatable dir, leaves
    # TMPDIR exactly as found. A run must never die over a temp path, and an
    # ad-hoc invocation must not be handed one that does not exist.
    local _fs_tmp="${ZBUILD_STAGE_SCRATCH:-}"
    if [[ -z "$_fs_tmp" && -n "${ZBUILD_STATE_DIR:-}" && -d "${ZBUILD_STATE_DIR}" ]]; then
        _fs_tmp="${ZBUILD_SCRATCH_ROOT:-$ZBUILD_STATE_DIR}/scratch/run-tmp"
    fi
    if [[ -n "$_fs_tmp" ]] && mkdir -p "$_fs_tmp" 2>/dev/null; then
        chmod 700 "$_fs_tmp" 2>/dev/null || true
        export TMPDIR="$_fs_tmp"
    fi
    local _v _names
    # The names read in this shell (${ ...; }, Bash 5.3): no pipe, no process.
    mapfile -t _names <<< "${ compgen -v 2>/dev/null; }"
    for _v in "${_names[@]}"; do
        [[ "$_v" == ZBUILD_* || "$_v" == _TPL_* || "$_v" == _ZB_* ]] || continue
        # #1873: one `unset` clears ONE binding. A name bound both `local -x` in
        # an enclosing frame and globally exported takes two — the first unset
        # peels the local and reveals the global, and the scrub silently leaks.
        # (lifecycle.sh's ADR-054 §3.1 `local -x` at the dispatch seam over the
        # runner's global export is exactly that shape.) Unset until it is gone;
        # `|| break` keeps a readonly name from spinning forever.
        #
        # `declare -p`, not `${!_v+x}`: the indirect form probes element 0, so an
        # EMPTY array or hash reads as unset and would survive a scrub that the
        # single-unset version cleared.
        # #2476: an engine-internal _ZB_* name stops being exported, and keeps
        # its value: code still running in this shell may read it, a program
        # it starts never sees it (an exported retry mark switched off every
        # retry inside the test stage's suite).
        # shellcheck disable=SC2163  # the name held in _v is the one un-exported
        if [[ "$_v" == _ZB_* ]]; then export -n "$_v" 2>/dev/null || true; continue; fi
        while declare -p "$_v" >/dev/null 2>&1; do unset "$_v" || break; done
    done
    exec 3>&-
    # #2108: the spawned test file or model never reads the caller's stdin. A
    # fresh user shell would have a terminal there; the engine has a
    # `while read … < <(…)` stream — the gate's SPEC-id roster — which a test
    # that reads stdin (or `claude -p`, which drains a non-TTY stdin into its
    # prompt) consumed whole, so the gate judged 1 SPEC of 14 (#1841).
    exec </dev/null
}
