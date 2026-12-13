#!/usr/bin/env bash
# core/pipeline/template-dispatch-units.sh — a template's dispatch units and its always-run stages
# Part of: core/pipeline/template.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _tpl_build_dispatch_units — assemble runner dispatch sequence ───────────
# Walks _TPL_STAGES[] in order. Each stage belongs to at most one cycle
# (validated above). On entering a cycle's first stage, emit one "cycle:<id>"
# unit covering the whole cycle. All other stages become "stage:<id>".
#
# ADR-026 / Wave 18-B (#707): when cycles nest (a cycle's `flow:` member is
# itself a cycle), the OUTERMOST enclosing cycle owns dispatch — the runner
# invokes cycle_orchestrator_run on the outermost, which then recurses into
# inner cycles via _TPL_STAGE_TYPE_<id>=cycle (Wave 17-B). The dispatch
# sequence must emit exactly one `cycle:<outermost>` unit covering all leaf
# stages reachable from the outermost cycle, in their _TPL_STAGES order.
# Without this folding, a leaf member of an inner cycle that is also the
# first member of the outer cycle would be absorbed into `cycle:<inner>`
# and the OUTER cycle would never appear in dispatch, silently dropping
# the outer loop (its rounds).
_tpl_build_dispatch_units() {
    _TPL_DISPATCH_UNITS=()
    # Map: stage → immediate enclosing cycle id (if any)
    local -A stage_to_cycle=()
    # Map: cycle_id → its parent cycle id (if any). A cycle A is the parent
    # of cycle B when A's CSV-stage list contains B as a member.
    local -A cycle_parent=()
    # Build a quick "is this id a registered cycle" set. We CANNOT rely on
    # _TPL_STAGE_TYPE_<id> here because _tpl_build_dispatch_units runs in
    # load_template BEFORE the type discriminator vars are populated. The
    # _TPL_CYCLES array IS populated by this point (translator topo pre-pass
    # registers cycles before this function fires).
    local -A is_cycle=()
    local _c
    for _c in "${_TPL_CYCLES[@]}"; do is_cycle[$_c]=1; done
    # ADR-039 (#1132): set of registered parallel group ids — a cycle's flow
    # member may name one; its LEAF members must fold under the enclosing
    # cycle unit (not a separate top-level "parallel:<gid>").
    local -A is_parallel=()
    local _pgid
    for _pgid in "${_TPL_PARALLEL_GROUPS[@]}"; do is_parallel[$_pgid]=1; done

    local cid
    for cid in "${_TPL_CYCLES[@]}"; do
        local safe="${cid//-/_}"
        local stages_var="_TPL_CYCLE_STAGES_${safe}"
        local stages_csv="${!stages_var:-}"
        local IFS_save="$IFS"; IFS=','
        # shellcheck disable=SC2206
        local -a cs=($stages_csv)
        IFS="$IFS_save"
        local s
        for s in "${cs[@]}"; do
            if [[ -n "${is_cycle[$s]:-}" ]]; then
                cycle_parent[$s]="$cid"
            elif [[ -n "${is_parallel[$s]:-}" ]]; then
                # ADR-039 (#1132): map the group's leaf members to the enclosing
                # cycle so they absorb under "cycle:<id>". Without this the leaves
                # would map only to stage_to_parallel and emit a stray top-level
                # "parallel:<gid>" unit, double-dispatching the group.
                local _pg_safe="${s//-/_}"
                local _pg_flow_var="_TPL_PARALLEL_FLOW_${_pg_safe}"
                local _pg_csv="${!_pg_flow_var:-}"
                local _pg_ifs="$IFS"; IFS=','
                # shellcheck disable=SC2206
                local -a _pg_ms=($_pg_csv)
                IFS="$_pg_ifs"
                local _pgm
                for _pgm in "${_pg_ms[@]}"; do
                    [[ -z "$_pgm" ]] && continue
                    [[ -z "${stage_to_cycle[$_pgm]:-}" ]] && stage_to_cycle[$_pgm]="$cid"
                done
            else
                # Inner cycle's claim wins over outer when they overlap (which
                # shouldn't happen under acyclicity, but be explicit). Don't
                # overwrite an existing entry.
                [[ -z "${stage_to_cycle[$s]:-}" ]] && stage_to_cycle[$s]="$cid"
            fi
        done
    done

    # Resolve each cycle to its outermost ancestor.
    local -A cycle_outermost=()
    for cid in "${_TPL_CYCLES[@]}"; do
        local cur="$cid" parent
        while :; do
            parent="${cycle_parent[$cur]:-}"
            [[ -z "$parent" ]] && break
            cur="$parent"
        done
        cycle_outermost[$cid]="$cur"
    done

    # ADR-039 (#1130): map each leaf stage → its enclosing parallel group (if
    # any). A parallel group folds to one "parallel:<gid>" unit, symmetric to
    # "cycle:<id>". Validation guarantees members are disjoint from cycles, so a
    # stage is in at most one of {cycle, parallel}.
    local -A stage_to_parallel=()
    local pg
    for pg in "${_TPL_PARALLEL_GROUPS[@]}"; do
        local psafe="${pg//-/_}"
        local pflow_var="_TPL_PARALLEL_FLOW_${psafe}"
        local pflow_csv="${!pflow_var:-}"
        local p_IFS_save="$IFS"; IFS=','
        # shellcheck disable=SC2206
        local -a pms=($pflow_csv)
        IFS="$p_IFS_save"
        local pm
        for pm in "${pms[@]}"; do
            [[ -z "$pm" ]] && continue
            [[ -z "${stage_to_parallel[$pm]:-}" ]] && stage_to_parallel[$pm]="$pg"
        done
    done

    # issue #1295 (ADR-047 §2): build a set of map group ids for O(1) lookup.
    # Map groups appear IN _TPL_STAGES (as the group id itself, not as members)
    # and emit a "map:<gid>" dispatch unit rather than "stage:<gid>".
    local -A is_map_group=()
    local _mg
    for _mg in "${_TPL_MAP_GROUPS[@]}"; do is_map_group[$_mg]=1; done

    local s
    local -A emitted_outer=()
    local -A emitted_parallel=()
    for s in "${_TPL_STAGES[@]}"; do
        local in_cycle="${stage_to_cycle[$s]:-}"
        local in_parallel="${stage_to_parallel[$s]:-}"
        if [[ -n "$in_cycle" ]]; then
            local outer="${cycle_outermost[$in_cycle]:-$in_cycle}"
            if [[ -z "${emitted_outer[$outer]:-}" ]]; then
                _TPL_DISPATCH_UNITS+=("cycle:$outer")
                emitted_outer[$outer]=1
            fi
            # subsequent stages absorbed under the outermost cycle unit
        elif [[ -n "$in_parallel" ]]; then
            if [[ -z "${emitted_parallel[$in_parallel]:-}" ]]; then
                _TPL_DISPATCH_UNITS+=("parallel:$in_parallel")
                emitted_parallel[$in_parallel]=1
            fi
            # subsequent members absorbed under the same parallel unit
        elif [[ -n "${is_map_group[$s]:-}" ]]; then
            # issue #1295: map group id is itself in _TPL_STAGES; emit one map unit.
            _TPL_DISPATCH_UNITS+=("map:$s")
        else
            _TPL_DISPATCH_UNITS+=("stage:$s")
        fi
    done
    # #2611 (ADR-068 §3): a stage requires only units the flow runs before it;
    # `all` is every one of them — #2614: but one marked not blocking
    # (`blocking: false`, as hydrate is) — and nothing open in the run (C2).
    local _rq_u _rq_id _rq_v _rq_n _rq_seen=" " _rq_blk=" " _rq_all _rq_bl
    for _rq_u in "${_TPL_DISPATCH_UNITS[@]}"; do
        _rq_id="${_rq_u#*:}"; _rq_v="_TPL_STAGE_REQUIRES_${_rq_id//-/_}"
        if [[ "${!_rq_v:-}" == all ]]; then
            _rq_all="${_rq_blk# }"; _rq_all="${_rq_all% }"
            printf -v "$_rq_v" '%s' "$_rq_all"; export "${_rq_v?}"
            printf -v "_TPL_REQUIRES_ALL_${_rq_id//-/_}" '%s' 1; export "_TPL_REQUIRES_ALL_${_rq_id//-/_}"
        fi
        for _rq_n in ${!_rq_v:-}; do
            if [[ "$_rq_seen" != *" $_rq_n "* ]]; then
                error "stage '$_rq_id' requires '$_rq_n', which is not a stage the flow runs before it"
                return 1
            fi
        done
        _rq_seen+="$_rq_id "
        _rq_bl="_TPL_STAGE_BLOCKING_${_rq_id//-/_}"
        [[ "${!_rq_bl:-}" == false ]] || _rq_blk+="$_rq_id "
    done
    # #2640 (ADR-068 §3): a loop's member requires only members its loop runs
    # before it, in the same round (the orchestrator asks, _cycle_requires_unmet_v);
    # `all` is every one of them but one marked not blocking. A member of a
    # parallel group or a map is refused: its siblings run beside it, not before.
    local _rq_seen_safe="${_rq_seen//-/_}" _rq_cid _rq_cv _rq_m _rq_found _rq_before
    local -a _rq_ms=()
    for _rq_v in "${!_TPL_STAGE_REQUIRES_@}"; do
        _rq_id="${_rq_v#_TPL_STAGE_REQUIRES_}"
        [[ "$_rq_seen_safe" == *" $_rq_id "* ]] && continue
        _rq_found=""
        for _rq_cid in "${_TPL_CYCLES[@]}"; do
            _rq_cv="_TPL_CYCLE_STAGES_${_rq_cid//-/_}"; _rq_before=" "
            IFS=',' read -r -a _rq_ms <<< "${!_rq_cv:-}"
            for _rq_m in "${_rq_ms[@]}"; do
                [[ "${_rq_m//-/_}" == "$_rq_id" ]] && { _rq_found="$_rq_m"; break; }
                _rq_before+="$_rq_m "
            done
            [[ -n "$_rq_found" ]] && break
        done
        if [[ -z "$_rq_found" ]]; then
            error "stage '$_rq_id': requires: is for a top-level stage or a loop's member, and '$_rq_id' runs inside a group"
            return 1
        fi
        if [[ "${!_rq_v:-}" == all ]]; then
            _rq_all=""
            for _rq_m in $_rq_before; do
                _rq_bl="_TPL_STAGE_BLOCKING_${_rq_m//-/_}"
                [[ "${!_rq_bl:-}" == false ]] || _rq_all+="${_rq_all:+ }$_rq_m"
            done
            printf -v "$_rq_v" '%s' "$_rq_all"; export "${_rq_v?}"
        fi
        for _rq_n in ${!_rq_v:-}; do
            if [[ "$_rq_before" != *" $_rq_n "* ]]; then
                error "stage '$_rq_found' requires '$_rq_n', which is not a member its loop runs before it"
                return 1
            fi
        done
    done
    return 0
}

# ─── ADR-027 helpers (Wave 17-B #703) ─────────────────────────────────────────
#
# ─── _tpl_parse_always_run <file> (#1831) ────────────────────────────────────
# Emit one `<id>|<roles>|<timeout_s>|<io_dests>|<io_tail>` line per entry in the
# template's top-level `always_run:` list, in declared order.
#
# SHAPE-INDEPENDENT on purpose. `always_run:` is a top-level key and its members
# are top-level sections in BOTH the ADR-027 shape and the legacy one, so this
# reads the file directly rather than riding either shape's row stream. The
# first cut of #1831 parsed it inside the new-shape translator; every old-shape
# template then silently lost its always-run stages, and the parity fixture
# (old shape, `extends: simple`) stopped running teardown at all.
#
# `roles` is emitted as the sentinel `__MISSING__` when the named stage has no
# top-level section, so the caller can tell "declared but undefined" (refuse the
# template) from "defined but roles-less" (also refuse, different message).
# Order is preserved by walking the list, not the section map.
_tpl_parse_always_run() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    awk '
        function trim(x) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", x); return x }
        # Top-level always_run:, block form.
        /^always_run:[[:space:]]*$/ { in_ar = 1; in_sec = ""; next }
        # Inline form: always_run: [a, b]
        /^always_run:[[:space:]]*\[/ {
            line = $0
            sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
            gsub(/[[:space:]]/, "", line)
            n = split(line, items, /,/)
            for (i = 1; i <= n; i++) if (items[i] != "") { ar_n++; ar[ar_n] = items[i] }
            in_ar = 0; in_sec = ""; next
        }
        in_ar && /^[[:space:]]+-[[:space:]]/ {
            item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
            if (item != "") { ar_n++; ar[ar_n] = item }
            next
        }
        # Any other top-level key closes the list and opens a possible section.
        /^[a-zA-Z_]/ {
            in_ar = 0; in_router = 0; in_roles = 0; in_io = 0; in_io_dests = 0
            in_sec = $0; sub(/:.*$/, "", in_sec); in_sec = trim(in_sec)
            seen[in_sec] = 1
            next
        }
        # Within a section: roles: and router.timeout_s.
        # BOTH list forms, because `_tpl_parse_stages_v2` accepts both and a
        # template author will model an always-run section on a flow stage.
        # Accepting only the inline form here would refuse a section that looks
        # exactly like every other one in the file.
        in_sec != "" && /^[[:space:]]+roles:/ {
            v = $0; sub(/^[[:space:]]+roles:[[:space:]]*/, "", v); v = trim(v)
            if (v ~ /\[/) {
                gsub(/^\[|\]$/, "", v); gsub(/[[:space:]]/, "", v)
                roles[in_sec] = v
                in_roles = 0
            } else if (v == "") {
                # Block form: the items are the indented `- x` lines below.
                in_roles = 1; roles[in_sec] = ""
            } else {
                roles[in_sec] = v
                in_roles = 0
            }
            in_router = 0
            next
        }
        in_sec != "" && in_roles && /^[[:space:]]+-[[:space:]]/ {
            v = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", v); v = trim(v)
            if (v != "") roles[in_sec] = (roles[in_sec] == "" ? v : roles[in_sec] "," v)
            next
        }
        in_sec != "" && /^[[:space:]]+router:[[:space:]]*$/ { in_router = 1; in_roles = 0; in_io = 0; next }
        # io.destinations and io.tail_lines, as a flow stage declares them
        # (ADR-015): without them the stage records nothing.
        in_sec != "" && /^[[:space:]]+io:[[:space:]]*$/ { in_io = 1; in_router = 0; in_roles = 0; next }
        in_sec != "" && in_io && /^[[:space:]]+destinations:/ {
            v = $0; sub(/^[[:space:]]+destinations:[[:space:]]*/, "", v)
            gsub(/^\[|\][[:space:]]*$/, "", v); gsub(/[[:space:]]/, "", v); io_d[in_sec] = v
            # Block form: the items are the indented `- x` lines below.
            in_io_dests = (v == "")
            next
        }
        in_sec != "" && in_io_dests && /^[[:space:]]+-[[:space:]]/ {
            v = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", v); v = trim(v)
            if (v != "") io_d[in_sec] = (io_d[in_sec] == "" ? v : io_d[in_sec] "," v)
            next
        }
        in_sec != "" && in_io && /^[[:space:]]+tail_lines:/ {
            in_io_dests = 0
            v = $0; sub(/^[[:space:]]+tail_lines:[[:space:]]*/, "", v); io_t[in_sec] = trim(v)
            next
        }
        in_sec != "" && in_router && /^[[:space:]]+timeout_s:/ {
            v = $0; sub(/^[[:space:]]+timeout_s:[[:space:]]*/, "", v); to[in_sec] = trim(v)
            next
        }
        # A key at section-attribute depth that is not router: closes the router block.
        in_sec != "" && /^[[:space:]]+[a-zA-Z_]+:/ && !/^[[:space:]]+timeout_s:/ { in_router = 0; in_roles = 0; in_io = 0; in_io_dests = 0 }
        END {
            for (i = 1; i <= ar_n; i++) {
                id = ar[i]
                if (!(id in seen)) { printf "%s|__MISSING__|\n", id; continue }
                printf "%s|%s|%s|%s|%s\n", id, (id in roles ? roles[id] : ""), (id in to ? to[id] : ""), \
                    (id in io_d ? io_d[id] : ""), (id in io_t ? io_t[id] : "")
            }
        }
    ' "$file"
}
