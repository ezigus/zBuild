#!/usr/bin/env bash
# Part of: core/pipeline/template.sh
# core/pipeline/template-new-shape.sh — the awk program _tpl_translate_new_shape
# runs (#2743: split into named steps, ADR-065 §6). Read once, when sourced.
#
# It reads an ADR-027 template and emits the same
# pipe-delimited row stream that _tpl_parse_stages_v2 + _tpl_parse_stage_definitions
# emit for the old shape. Output is two streams separated by an ASCII Unit
# Separator (\037): <stage_rows>\037<defs_rows>.
#
# Strategy: a single AWK pass walks the file in two phases:
#   1. Read top-level `flow:` block → ordered list of stage IDs.
#   2. Read every top-level stage section (key at column 0, not in the
#      reserved set {id, name, extends, defaults, flow, _comment}). For each
#      section emit either:
#        - a defs-style row (always — gives downstream the attr payload), AND
#        - a stage row in flow-order:
#            * leaf  → S| row in the position determined by the top-level
#                      flow index
#            * cycle → IC| row at that position
# Keeping the existing pipe schema means downstream consumers (validators,
# orchestrator, runner) need zero changes.

# Not named _TPL_*: tests and the env scrub clear that namespace, which is a
# loaded template's state; this is code, read once.
# shellcheck disable=SC2034,SC2016  # used by _tpl_translate_new_shape in template.sh; awk text, not expanded
_ZBUILD_TEMPLATE_NS_AWK='
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function strip_inline_list(line,    s) {
        s = line; sub(/^[^[]*\[/, "", s); sub(/\].*$/, "", s)
        gsub(/[[:space:]]/, "", s); return s
    }
    function is_reserved(k) {
        # Template-level metadata keys (not stage sections). merge_policy is an
        # ADR-069 §9 per-template knob; reserving it stops the new-shape
        # translator from emitting it as a phantom stage definition (#968 review).
        return (k == "id" || k == "name" || k == "extends" || k == "defaults" \
                || k == "flow" || k == "_comment" || k == "merge_policy" \
                || k == "always_run" || k == "branch")
    }
    BEGIN {
        in_flow = 0
        flow_n = 0
        cur_key = ""
        cur_indent_unit = 2
        # per-section accumulators
        sec_type = "leaf"
        sec_roles = ""; sec_strategy = ""; sec_io_dests = ""; sec_io_tail = ""
        sec_io_redact = ""; sec_rt = ""; sec_rmt = ""; sec_rmi = ""; sec_rre = ""; sec_blocking = ""; sec_fail_on = ""; sec_requires = ""
        # cycle accumulators
        cyc_flow = ""; cyc_max = ""; cyc_on_max = "continue"
        cyc_gone = ""
        # #2271: a backward-jump key is refused at load (cyc_rb_declared).
        cyc_rb_declared = 0
        cyc_desc = ""
        cyc_unowned = ""; cyc_stop = ""
        # issue #1295 (ADR-054 §3): map-group accumulators.
        map_over = ""; map_elements = ""; map_max = ""; map_onerr = "continue"; map_as = ""; in_map_elems = 0
        nfb = 0
        in_roles = 0; in_io_block = 0; in_io_dests = 0; in_router_block = 0
        in_cflow = 0; in_gone = 0
    }
    function reset_section(    i) {
        sec_type = "leaf"
        sec_roles = ""; sec_strategy = ""; sec_io_dests = ""; sec_io_tail = ""
        sec_io_redact = ""; sec_rt = ""; sec_rmt = ""; sec_rmi = ""; sec_rre = ""; sec_blocking = ""; sec_fail_on = ""; sec_requires = ""
        cyc_flow = ""; cyc_max = ""; cyc_on_max = "continue"
        cyc_gone = ""
        # #2271: a backward-jump key is refused at load (cyc_rb_declared).
        cyc_rb_declared = 0
        cyc_desc = ""
        cyc_unowned = ""; cyc_stop = ""
        # issue #1295 (ADR-054 §3): map-group accumulators.
        map_over = ""; map_elements = ""; map_max = ""; map_onerr = "continue"; map_as = ""; in_map_elems = 0
        nfb = 0
        in_roles = 0; in_io_block = 0; in_io_dests = 0; in_router_block = 0
        in_cflow = 0; in_gone = 0
    }
    function flush_section(   k) {
        if (cur_key == "" || is_reserved(cur_key)) return
        # Always emit a defs-style row carrying the attr payload — downstream
        # code already merges this into stage_def_row[].
        defs_out = defs_out cur_key "|" sec_roles "|" sec_strategy "|" \
                   sec_io_dests "|" sec_io_tail "|" sec_io_redact "|" \
                   sec_rt "|" sec_rmt "|" sec_rmi "|" sec_rre "\n"
        # Stash per-key so we can also emit per-stage rows in flow order.
        sec_kind[cur_key] = sec_type
        sec_payload[cur_key] = sec_roles "|" sec_strategy "|" sec_io_dests "|" \
                               sec_io_tail "|" sec_io_redact "|" sec_rt "|" sec_rmt "|" sec_rmi "|" sec_rre
        # ADR-027 (CQ-3 / issue #863): stash blocking attribute for BL| row emission.
        sec_blocking_val[cur_key] = sec_blocking
        # #2368: the fail rule of a stage — the severities that make it fail.
        sec_fail_on_val[cur_key] = sec_fail_on
        sec_requires_val[cur_key] = sec_requires
        if (sec_type == "cycle") {
            cyc_data[cur_key] = cyc_flow "|" cyc_max "|" cyc_on_max "|" cyc_desc
            if (cyc_gone != "") cyc_gone_v[cur_key] = cyc_gone
            if (cyc_unowned != "") cyc_unowned_v[cur_key] = cyc_unowned
            if (cyc_stop != "") cyc_stop_v[cur_key] = cyc_stop
            if (cyc_rb_declared) cyc_rb_seen[cur_key] = 1
        }
        # issue #1295 (ADR-054 §3): stash map-group data for IM| emission.
        # map_data carries: over|elements_csv|max|onerr|agg|as — the loader wires
        # these into _TPL_MAP_* vars and the runner dispatches via _strategy_run_map.
        # (The full IM| row prepends <gid> and appends the shared sec_payload —
        # roles|io_dests|io_tail|router…; see the IM| print site for the schema.)
        if (sec_type == "map") {
            map_data[cur_key] = map_over "|" map_elements "|" map_max "|" map_onerr "|" map_as
        }
    }

    # ── Top-level flow: list ──────────────────────────────────────────────────
    # Block form: `flow:` then `- a` / `- b` items.
    /^flow:[[:space:]]*$/ {
        flush_section(); reset_section(); cur_key = ""
        in_flow = 1; next
    }
    # Copilot P2: inline-list form: `flow: [a, b, c]` on a single line.
    /^flow:[[:space:]]*\[/ {
        flush_section(); reset_section(); cur_key = ""
        line = $0
        sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
        gsub(/[[:space:]]/, "", line)
        n = split(line, items, /,/)
        for (i = 1; i <= n; i++) {
            if (items[i] != "") { flow_n++; flow[flow_n] = items[i] }
        }
        in_flow = 0
        next
    }
    in_flow && /^[[:space:]]+-[[:space:]]/ {
        item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
        if (item != "") { flow_n++; flow[flow_n] = item }
        next
    }

    # Top-level non-indented line — end any current scope.
    /^[a-zA-Z_]/ {
        in_flow = 0
        flush_section(); reset_section()
        line = $0
        cur_key = line; sub(/:.*$/, "", cur_key); cur_key = trim(cur_key)
        next
    }

    # ── Within a stage section ────────────────────────────────────────────────
    # A line of a stage section: the keys every stage may carry, then the
    # keys of a loop, then those of a map group. Each step returns 1 when it read
    # the line.
    cur_key != "" && !is_reserved(cur_key) {
        if (stage_key()) next
        if (sec_type == "cycle" && cycle_key()) next
        if (sec_type == "map" && map_key()) next
        next
    }

    # stage_key — the keys any stage section may carry (type, roles, strategy,
    # io, router, blocking, requires, fail_on).
    function stage_key() {
        # type:
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*cycle[[:space:]]*$/) {
            sec_type = "cycle"; return 1
        }
        # ADR-021 §1: type: parallel is gone; noted, to be refused.
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*parallel[[:space:]]*$/) {
            par_gone[cur_key] = 1; return 1
        }
        # issue #1295 (ADR-054 §3): map group discriminator.
        if ($0 ~ /^[[:space:]]+type:[[:space:]]*map[[:space:]]*$/) {
            sec_type = "map"; return 1
        }
        # roles:
        if ($0 ~ /^[[:space:]]+roles:/) {
            in_roles = 0
            line = $0
            if (line ~ /\[/) {
                sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
                gsub(/[[:space:]]/, "", line); sec_roles = line
            } else { in_roles = 1 }
            return 1
        }
        if (in_roles && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
            if (item != "") sec_roles = (sec_roles == "" ? item : sec_roles "," item)
            return 1
        }
        if (in_roles) { in_roles = 0 }
        # strategy:
        if ($0 ~ /^[[:space:]]+strategy:/) {
            v = $0; sub(/^[[:space:]]+strategy:[[:space:]]*/, "", v); sec_strategy = trim(v); return 1
        }
        # io block
        if ($0 ~ /^[[:space:]]+io:[[:space:]]*$/) {
            in_io_block = 1; in_router_block = 0; return 1
        }
        if ($0 ~ /^[[:space:]]+router:[[:space:]]*$/) {
            in_io_block = 0; in_router_block = 1; return 1
        }
        if (in_io_block && $0 ~ /^[[:space:]]+destinations:/) {
            line = $0
            if (line ~ /\[/) {
                sub(/^[^[]*\[/, "", line); sub(/\].*$/, "", line)
                gsub(/[[:space:]]/, "", line); sec_io_dests = line; in_io_dests = 0
            } else { in_io_dests = 1 }
            return 1
        }
        if (in_io_dests && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
            if (item != "") sec_io_dests = (sec_io_dests == "" ? item : sec_io_dests "," item)
            return 1
        }
        if (in_io_block && $0 ~ /^[[:space:]]+tail_lines:/) {
            v = $0; sub(/^[[:space:]]+tail_lines:[[:space:]]*/, "", v); sec_io_tail = trim(v); return 1
        }
        if (in_io_block && $0 ~ /^[[:space:]]+redact:/) {
            v = $0; sub(/^[[:space:]]+redact:[[:space:]]*/, "", v); sec_io_redact = trim(v); return 1
        }
        if (in_router_block && $0 ~ /^[[:space:]]+timeout_s:/) {
            v = $0; sub(/^[[:space:]]+timeout_s:[[:space:]]*/, "", v); sec_rt = trim(v); return 1
        }
        if (in_router_block && $0 ~ /^[[:space:]]+max_turns:/) {
            v = $0; sub(/^[[:space:]]+max_turns:[[:space:]]*/, "", v); sec_rmt = trim(v); return 1
        }
        if (in_router_block && $0 ~ /^[[:space:]]+max_iterations:/) {
            # router.max_iterations vs cycle.max_iterations distinguished by context.
            if (sec_type == "cycle") {
                v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); cyc_max = trim(v)
            } else {
                v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); sec_rmi = trim(v)
            }
            return 1
        }
        if (in_router_block && $0 ~ /^[[:space:]]+retries:/) {
            v = $0; sub(/^[[:space:]]+retries:[[:space:]]*/, "", v); sec_rre = trim(v); return 1
        }
        # blocking: (ADR-027 / CQ-3 #863) — leaf stage attribute; ignored for cycles.
        if ($0 ~ /^[[:space:]]+blocking:/) {
            v = $0; sub(/^[[:space:]]+blocking:[[:space:]]*/, "", v); sec_blocking = trim(v); return 1
        }
        # requires: (#2611, ADR-021 §2) — earlier stages that must have passed, a flow list.
        if ($0 ~ /^[[:space:]]+requires:/) {
            v = $0; sub(/^[[:space:]]+requires:[[:space:]]*/, "", v)
            gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); sec_requires = trim(v)
            # A block list (the names on the lines below) is not read: say so.
            if (sec_requires == "") sec_requires = "<not a flow list>"
            return 1
        }
        # fail_on: (#2368) — the severities that make the stage fail, a flow list.
        if ($0 ~ /^[[:space:]]+fail_on:/) {
            v = $0; sub(/^[[:space:]]+fail_on:[[:space:]]*/, "", v)
            gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); sec_fail_on = trim(v); return 1
        }
        return 0
    }

    # ── cycle-only: cycle_key ─────────────────────────────────────────────────────────
    function cycle_key() {
        if ($0 ~ /^[[:space:]]+flow:/) {
            in_cflow = 0
            if ($0 ~ /\[/) {
                cyc_flow = strip_inline_list($0); in_cflow = 0
            } else { in_cflow = 1 }
            in_gone = 0
            return 1
        }
        if (in_cflow && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
            if (item != "") cyc_flow = (cyc_flow == "" ? item : cyc_flow "," item)
            return 1
        }
        if (in_cflow && $0 ~ /^[[:space:]]+[a-z_]+:/) { in_cflow = 0 }
        if ($0 ~ /^[[:space:]]+max_iterations:/) {
            v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); cyc_max = trim(v); return 1
        }
        if ($0 ~ /^[[:space:]]+on_max:/) {
            v = $0; sub(/^[[:space:]]+on_max:[[:space:]]*/, "", v); cyc_on_max = trim(v); return 1
        }
        # ADR-021 §2: the members whose failure ends the run, a flow list.
        if ($0 ~ /^[[:space:]]+stop_run_on_fail:/) {
            v = $0; sub(/^[[:space:]]+stop_run_on_fail:[[:space:]]*/, "", v)
            gsub(/[\[\],]/, " ", v); gsub(/[[:space:]]+/, " ", v); cyc_stop = trim(v); return 1
        }
        # ADR-067 §1 (amended 2026-10-11): read only so the loader can
        # refuse it (UO row) — the key was removed.
        if ($0 ~ /^[[:space:]]+unowned:/) {
            v = $0; sub(/^[[:space:]]+unowned:[[:space:]]*/, "", v); cyc_unowned = trim(v); return 1
        }
        # #831: optional operator-facing description. Strip a single
        # layer of surrounding "..." or single-quotes; never used in
        # control flow.
        if ($0 ~ /^[[:space:]]+description:[[:space:]]*/) {
            v = $0; sub(/^[[:space:]]+description:[[:space:]]*/, "", v); v = trim(v)
            gsub(/^"|"$/, "", v); gsub(/^'\''|'\''$/, "", v)
            cyc_desc = v; return 1
        }
        # #2271 (ADR-068): the key is refused at load — nested loops replace it.
        if ($0 ~ /^[[:space:]]+route_back:/) { cyc_rb_declared = 1; return 1 }   # #2271 refusal
        # Audit C1 (ADR-077): a loop ends by the records; its own exit
        # condition is refused at load (XW row), its lines skipped.
        # plateau/divergence/velocity_plateau were never read (audit C8).
        if ($0 ~ /^[[:space:]]+(exit_when|until|abort_when|plateau|divergence|velocity_plateau):/) {
            v = $0; sub(/^[[:space:]]+/, "", v); sub(/:.*$/, "", v)
            if (cyc_gone == "") cyc_gone = v
            in_gone = 1; in_cflow = 0; return 1
        }
        if (in_gone && $0 ~ /^[[:space:]]+(-|stage:|field:|op:|value:|all:|any:|window:)/) return 1
        in_gone = 0
        return 0
    }

    # ── map-only: map_key (issue #1295, ADR-054 §3) ───────────────────────────────
        # `type: map` group: elements: [stage, ...], io:, router:, max_parallel:,
        # on_member_error:. The io/router knobs are set on each stage
        # it lists, and live in the standard sec_* fields. over:/as: are noted to
        # be refused (ADR-021 §1).
    function map_key() {
        if ($0 ~ /^[[:space:]]+over:/) {
            v = $0; sub(/^[[:space:]]+over:[[:space:]]*/, "", v); map_over = trim(v); return 1
        }
        if ($0 ~ /^[[:space:]]+elements:/) {
            in_map_elems = 0
            if ($0 ~ /\[/) {
                map_elements = strip_inline_list($0); in_map_elems = 0
            } else { in_map_elems = 1; match($0, /^ */); elems_ind = RLENGTH }
            return 1
        }
        # ADR-021 §1: an element is the name of a stage (`- lens-security`);
        # one that carries settings of its own (`- id: x` / `persona: y`) is
        # refused: the settings of a stage are in its stage file.
        if (in_map_elems && $0 ~ /^[[:space:]]+-[[:space:]]/) {
            item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
            if (item ~ /^[a-z_]+:/) { map_as = (map_as == "" ? "element settings" : map_as); sub(/^id:[[:space:]]*/, "", item); item = trim(item) }
            if (item != "") map_elements = (map_elements == "" ? item : map_elements "," item)
            return 1
        }
        if (in_map_elems && $0 ~ /^[[:space:]]+[a-z_]+:/) {
            match($0, /^ */)
            if (RLENGTH > elems_ind) { map_as = (map_as == "" ? "element settings" : map_as); return 1 }
            in_map_elems = 0
        }
        if ($0 ~ /^[[:space:]]+max_parallel:/) {
            v = $0; sub(/^[[:space:]]+max_parallel:[[:space:]]*/, "", v); map_max = trim(v); return 1
        }
        if ($0 ~ /^[[:space:]]+on_member_error:/) {
            v = $0; sub(/^[[:space:]]+on_member_error:[[:space:]]*/, "", v); map_onerr = trim(v); return 1
        }
        # ADR-021 §1: `as:` (an env var given each element) is gone; noted
        # here so the loader refuses it.
        if ($0 ~ /^[[:space:]]+as:/) { map_as = "as:"; return 1 }
        return 0
    }

    END { emit_rows() }

    # emit_rows — the stage rows in flow order, the per-stage rows, then the
    # defs stream after the separator.
    function emit_rows(    i, k, kind, p) {
        flush_section()
        for (k in par_gone) print "XP|" k

        # ADR-027 (Wave 17-B): emit rows in top-level flow order. For each
        # cycle in the flow, first DFS-emit descendant cycles (innermost
        # first) so the loader registers nested cycles before their parents.
        # The loader IC handler then sees a parent cycle whose members may
        # include already-registered cycle ids, and expands them into the
        # flat _TPL_STAGES[] view recursively.
        for (i = 1; i <= flow_n; i++) {
            k = flow[i]
            kind = sec_kind[k]
            if (kind == "") kind = "leaf"
            if (kind == "cycle") {
                emit_cycle_dfs(k)
            } else if (kind == "map") {
                # issue #1295 (ADR-054 §3): one IM| row at the group flow position.
                # Format: <gid>|<over>|<elements_csv>|<max>|<onerr>|<agg>|<as>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>|<rre>
                # roles/strategy/io/router come from sec_payload (shared across all elements).
                # #1312: added strategy, io_redact, router_max_iterations (rmi), router_retries (rre).
                print "IM|" k "|" map_data[k] "|" sec_payload[k]
            } else {
                p = sec_payload[k]
                print "S|" k "|" p
            }
        }
        # ADR-027 (CQ-3 / issue #863): BL| rows for blocking leaf stages.
        for (k in cyc_stop_v) print "SR|" k "|" cyc_stop_v[k]
        for (k in sec_fail_on_val) {
            if (sec_fail_on_val[k] != "") print "FO|" k "|" sec_fail_on_val[k]
        }
        for (k in sec_requires_val) {
            if (sec_requires_val[k] != "") print "RQ|" k "|" sec_requires_val[k]
        }
        for (k in sec_blocking_val) {
            if (sec_blocking_val[k] == "true" || sec_blocking_val[k] == "false") print "BL|" k "|" sec_blocking_val[k]
        }
        # Now defs stream (separator US, second half)
        printf "%s", US
        for (k in sec_payload) {
            print k "|" sec_payload[k]
        }
    }

    function emit_cycle_dfs(k,    j, mems, m, n) {
        if (emitted[k]) return
        emitted[k] = 1
        # Recurse into descendant cycles first.
        n = split(cyc_flow_per[k] ? cyc_flow_per[k] : extract_cyc_flow(k), mems, /,/)
        for (j = 1; j <= n; j++) {
            m = mems[j]
            if (sec_kind[m] == "cycle") {
                emit_cycle_dfs(m)
            } else if (sec_kind[m] == "map" && !emitted[m]) {
                # #2433: a map group in a loop (the review lenses) is
                # registered (IM| row) before the loop, like a parallel group,
                # so it runs as a map member — not as one plain stage.
                emitted[m] = 1
                print "IM|" m "|" map_data[m] "|" sec_payload[m]
            }
        }
        d = cyc_data[k]
        print "IC|" k "|" d
        if (cyc_rb_seen[k]) print "RB|" k   # #2271 refusal
        if (cyc_gone_v[k] != "") print "XW|" k "|" cyc_gone_v[k]   # audit C1 refusal
        # A removed key, emitted so the loader refuses it.
        if (cyc_unowned_v[k] != "") print "UO|" k "|" cyc_unowned_v[k]
    }
    function extract_cyc_flow(k,    d) {
        # cyc_data[k] = cyc_flow|cmax|conmax|cdesc
        d = cyc_data[k]
        sub(/\|.*$/, "", d)
        return d
    }
'
