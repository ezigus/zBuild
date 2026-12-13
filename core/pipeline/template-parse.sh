#!/usr/bin/env bash
# core/pipeline/template-parse.sh — reading a template's stages and stage definitions
# Part of: core/pipeline/template.sh — moved out of it whole (no behaviour change), sourced by it.
# Sourced library: inherits the caller's shell options; do NOT add set -euo.

# ─── _tpl_parse_stages_v2 — parse `stages:` block with inline cycle support ──
# ADR-021 v2 (#585). Single AWK pass over `stages:` emits interleaved rows:
#   S|<id>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>
#     for regular `- id:` stage entries (full attr payload, same shape as the
#     legacy _tpl_parse_stage_data output)
#   IC|<cid>|<cstages_csv>|<cmax>|<conmax>|<cplateau>|<cdiverg>|<cvelopl>|<cdesc>
#   XW|<cid>|<key> for a loop that declares its own exit condition (refused)
#     for `- id: …; type: cycle` entries. <cdesc> is the optional operator-
#     facing description (#831); empty when the YAML omits `description:`.
# Caller distinguishes by leading tag; preserves declaration order.
_tpl_parse_stages_v2() {
    local file="$1"
    awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function strip_inline_list(line,    s) {
        s = line
        sub(/^[^[]*\[/, "", s)
        sub(/\].*$/, "", s)
        gsub(/[[:space:]]/, "", s)
        return s
    }
    function flush_entry(   k) {
        if (current_id == "") return
        if (entry_kind == "cycle") {
            print "IC|" current_id "|" cstages "|" cmax "|" conmax "|" cplateau "|" cdiverg "|" cvelopl "|" cdesc
            if (cgone != "") print "XW|" current_id "|" cgone
        } else {
            print "S|" current_id "|" current_roles "|" current_strategy "|" current_io_dests "|" current_io_tail "|" current_io_redact "|" current_router_timeout "|" current_router_max_turns "|" current_router_max_iterations "|" current_router_retries
        }
    }
    function reset_entry() {
        current_id = ""; entry_kind = "stage"
        current_roles = ""; current_strategy = ""; current_io_dests = ""
        current_io_tail = ""; current_io_redact = ""; current_router_timeout = ""
        current_router_max_turns = ""; current_router_max_iterations = ""; current_router_retries = ""
        cstages = ""; cmax = ""; conmax = ""; cgone = ""
        cplateau = ""; cdiverg = ""; cvelopl = ""; cdesc = ""
        nfb = 0
        in_roles = 0; in_io_dests = 0; in_io_block = 0; in_router_block = 0
        in_stages_list = 0; in_until = 0; in_plateau = 0; in_diverg = 0; in_velopl = 0
    }
    BEGIN { reset_entry() }
    /^stages:[[:space:]]*$/ { in_stages = 1; next }
    in_stages && /^[a-zA-Z_]/ {
        flush_entry()
        reset_entry()
        in_stages = 0
        next
    }
    in_stages && /^[[:space:]]*-[[:space:]]*id:/ {
        flush_entry()
        reset_entry()
        sid = $0
        sub(/^[[:space:]]*-[[:space:]]*id:[[:space:]]*/, "", sid)
        current_id = trim(sid)
        next
    }
    in_stages && current_id != "" && /^[[:space:]]+type:[[:space:]]*cycle[[:space:]]*$/ {
        entry_kind = "cycle"
        next
    }

    # ── cycle-only fields ────────────────────────────────────────────────────
    in_stages && entry_kind == "cycle" && /^[[:space:]]+stages:/ {
        in_until = 0; in_plateau = 0; in_diverg = 0; in_velopl = 0
        if ($0 ~ /\[/) {
            cstages = strip_inline_list($0)
            in_stages_list = 0
        } else {
            in_stages_list = 1
        }
        next
    }
    in_stages && entry_kind == "cycle" && in_stages_list && /^[[:space:]]+-[[:space:]]/ {
        item = $0; sub(/^[[:space:]]+-[[:space:]]+/, "", item); item = trim(item)
        if (item != "") cstages = (cstages == "" ? item : cstages "," item)
        next
    }
    in_stages && entry_kind == "cycle" && in_stages_list && /^[[:space:]]+[a-z_]+:/ { in_stages_list = 0 }
    in_stages && entry_kind == "cycle" && /^[[:space:]]+max_iterations:/ {
        v = $0; sub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); cmax = trim(v); next
    }
    in_stages && entry_kind == "cycle" && /^[[:space:]]+on_max:/ {
        v = $0; sub(/^[[:space:]]+on_max:[[:space:]]*/, "", v); conmax = trim(v); next
    }
    # #831: optional operator-facing description. Renderer-only; never used in
    # control flow. Strip a single layer of surrounding "..." or '...' quotes.
    in_stages && entry_kind == "cycle" && /^[[:space:]]+description:[[:space:]]*/ {
        v = $0; sub(/^[[:space:]]+description:[[:space:]]*/, "", v); v = trim(v)
        gsub(/^"|"$/, "", v); gsub(/^'\''|'\''$/, "", v)
        cdesc = v; next
    }
    # Audit C1 (ADR-077): a loop ends by the records; its own exit condition
    # is refused at load (XW row), its lines skipped.
    in_stages && entry_kind == "cycle" && /^[[:space:]]+(until|exit_when|abort_when):/ {
        v = $0; sub(/^[[:space:]]+/, "", v); sub(/:.*$/, "", v)
        if (cgone == "") cgone = v
        in_until = 1; in_plateau = 0; in_diverg = 0; in_velopl = 0; next
    }
    in_stages && entry_kind == "cycle" && in_until && /^[[:space:]]+(-|stage:|field:|op:|value:|all:|any:)/ { next }
    in_stages && entry_kind == "cycle" && /^[[:space:]]+plateau:[[:space:]]*$/ { in_plateau = 1; in_until = 0; in_diverg = 0; in_velopl = 0; next }
    in_stages && entry_kind == "cycle" && in_plateau && /^[[:space:]]+window:/ {
        v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cplateau = trim(v); next
    }
    in_stages && entry_kind == "cycle" && /^[[:space:]]+divergence:[[:space:]]*$/ { in_diverg = 1; in_until = 0; in_plateau = 0; in_velopl = 0; next }
    in_stages && entry_kind == "cycle" && in_diverg && /^[[:space:]]+window:/ {
        v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cdiverg = trim(v); next
    }
    in_stages && entry_kind == "cycle" && /^[[:space:]]+velocity_plateau:[[:space:]]*$/ { in_velopl = 1; in_until = 0; in_plateau = 0; in_diverg = 0; next }
    in_stages && entry_kind == "cycle" && in_velopl && /^[[:space:]]+window:/ {
        v = $0; sub(/^[[:space:]]+window:[[:space:]]*/, "", v); cvelopl = trim(v); next
    }
    # ── regular-stage fields (entry_kind == "stage") ────────────────────────
    in_stages && entry_kind == "stage" && in_roles && /^[[:space:]]*-[[:space:]]/ {
        item = $0; gsub(/^[[:space:]]*-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
        if (item != "") {
            if (current_roles == "") current_roles = item
            else current_roles = current_roles "," item
        }
        next
    }
    in_stages && entry_kind == "stage" && in_roles { in_roles = 0 }
    in_stages && entry_kind == "stage" && in_io_dests && /^[[:space:]]*-[[:space:]]/ {
        item = $0; gsub(/^[[:space:]]*-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
        if (item != "") {
            if (current_io_dests == "") current_io_dests = item
            else current_io_dests = current_io_dests "," item
        }
        next
    }
    in_stages && entry_kind == "stage" && in_io_dests { in_io_dests = 0 }
    in_stages && entry_kind == "stage" && current_id != "" && /roles:/ {
        roles_line = $0
        if (roles_line ~ /\[/) {
            sub(/^[^[]*\[/, "", roles_line)
            sub(/\].*$/, "", roles_line)
            gsub(/[[:space:]]/, "", roles_line)
            current_roles = roles_line
        } else { in_roles = 1 }
        next
    }
    in_stages && entry_kind == "stage" && current_id != "" && /^[[:space:]]+strategy:/ {
        in_io_block = 0; in_io_dests = 0; in_router_block = 0
        current_strategy = $0
        gsub(/^[[:space:]]+strategy:[[:space:]]*/, "", current_strategy)
        gsub(/[[:space:]]*$/, "", current_strategy)
        next
    }
    in_stages && entry_kind == "stage" && current_id != "" && /^[[:space:]]+io:[[:space:]]*$/ {
        in_io_block = 1; in_router_block = 0; next
    }
    in_stages && entry_kind == "stage" && current_id != "" && /^[[:space:]]+router:[[:space:]]*$/ {
        in_io_block = 0; in_io_dests = 0; in_router_block = 1; next
    }
    in_stages && entry_kind == "stage" && in_router_block && /^[[:space:]]+timeout_s:/ {
        rt = $0; gsub(/^[[:space:]]+timeout_s:[[:space:]]*/, "", rt); gsub(/[[:space:]]*$/, "", rt); current_router_timeout = rt; next
    }
    in_stages && entry_kind == "stage" && in_router_block && /^[[:space:]]+max_turns:/ {
        rmt = $0; gsub(/^[[:space:]]+max_turns:[[:space:]]*/, "", rmt); gsub(/[[:space:]]*$/, "", rmt); current_router_max_turns = rmt; next
    }
    in_stages && entry_kind == "stage" && in_router_block && /^[[:space:]]+max_iterations:/ {
        rmi = $0; gsub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", rmi); gsub(/[[:space:]]*$/, "", rmi); current_router_max_iterations = rmi; next
    }
    in_stages && entry_kind == "stage" && in_router_block && /^[[:space:]]+retries:/ {
        rre = $0; gsub(/^[[:space:]]+retries:[[:space:]]*/, "", rre); gsub(/[[:space:]]*$/, "", rre); current_router_retries = rre; next
    }
    in_stages && entry_kind == "stage" && in_router_block && /^[[:space:]]+[a-z_]+:/ { next }
    in_stages && entry_kind == "stage" && in_io_block && /^[[:space:]]+destinations:/ {
        dest_line = $0
        if (dest_line ~ /\[/) {
            sub(/^[^[]*\[/, "", dest_line)
            sub(/\].*$/, "", dest_line)
            gsub(/[[:space:]]/, "", dest_line)
            current_io_dests = dest_line
            in_io_dests = 0
        } else { in_io_dests = 1 }
        next
    }
    in_stages && entry_kind == "stage" && in_io_block && /^[[:space:]]+tail_lines:/ {
        tl = $0; gsub(/^[[:space:]]+tail_lines:[[:space:]]*/, "", tl); gsub(/[[:space:]]*$/, "", tl); current_io_tail = tl; in_io_dests = 0; next
    }
    in_stages && entry_kind == "stage" && in_io_block && /^[[:space:]]+redact:/ {
        rd = $0; gsub(/^[[:space:]]+redact:[[:space:]]*/, "", rd); gsub(/[[:space:]]*$/, "", rd); current_io_redact = rd; in_io_dests = 0; next
    }
    END { flush_entry() }
    ' "$file"
}

# ─── _tpl_parse_stage_definitions — parse `stage_definitions:` map (v2) ─────
# Emits one S|<id>|<roles>|<strategy>|<io_dests>|<io_tail>|<io_redact>|<rt>|<rmt>|<rmi>
# row per definition. Same payload shape as _tpl_parse_stage_data so the load
# pipeline can consume both streams uniformly.
_tpl_parse_stage_definitions() {
    local file="$1"
    awk '
    function trim(s) { sub(/^[[:space:]]+/, "", s); sub(/[[:space:]]+$/, "", s); return s }
    function flush_def() {
        if (cur_id == "")
            return
        print cur_id "|" cur_roles "|" cur_strategy "|" cur_io_dests "|" cur_io_tail "|" cur_io_redact "|" cur_rt "|" cur_rmt "|" cur_rmi "|" cur_rre
    }
    function reset_def() {
        cur_id = ""; cur_roles = ""; cur_strategy = ""
        cur_io_dests = ""; cur_io_tail = ""; cur_io_redact = ""
        cur_rt = ""; cur_rmt = ""; cur_rmi = ""; cur_rre = ""
        in_roles = 0; in_io_block = 0; in_io_dests = 0; in_router_block = 0
    }
    BEGIN { reset_def() }
    /^stage_definitions:[[:space:]]*$/ { in_defs = 1; next }
    in_defs && /^[a-zA-Z_]/ { flush_def(); reset_def(); in_defs = 0; next }
    # Each top-level def is "  <id>:" (2-space indent).
    in_defs && /^[[:space:]]+[a-zA-Z_][a-zA-Z0-9_-]*:[[:space:]]*$/ {
        # Distinguish "  <id>:" (indent 2) from deeper "    <field>:" (indent 4+).
        line = $0
        indent = match(line, /[^ ]/) - 1
        if (indent == 2) {
            flush_def(); reset_def()
            cur_id = line; gsub(/^[[:space:]]+/, "", cur_id); gsub(/:[[:space:]]*$/, "", cur_id)
            next
        }
    }
    in_defs && cur_id != "" && in_roles && /^[[:space:]]+-[[:space:]]/ {
        item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
        if (item != "") {
            if (cur_roles == "") cur_roles = item
            else cur_roles = cur_roles "," item
        }
        next
    }
    in_defs && cur_id != "" && in_roles { in_roles = 0 }
    in_defs && cur_id != "" && in_io_dests && /^[[:space:]]+-[[:space:]]/ {
        item = $0; gsub(/^[[:space:]]+-[[:space:]]+/, "", item); gsub(/[[:space:]]*$/, "", item)
        if (item != "") {
            if (cur_io_dests == "") cur_io_dests = item
            else cur_io_dests = cur_io_dests "," item
        }
        next
    }
    in_defs && cur_id != "" && in_io_dests { in_io_dests = 0 }
    in_defs && cur_id != "" && /^[[:space:]]+roles:/ {
        roles_line = $0
        if (roles_line ~ /\[/) {
            sub(/^[^[]*\[/, "", roles_line)
            sub(/\].*$/, "", roles_line)
            gsub(/[[:space:]]/, "", roles_line)
            cur_roles = roles_line
        } else { in_roles = 1 }
        next
    }
    in_defs && cur_id != "" && /^[[:space:]]+strategy:/ {
        in_io_block = 0; in_io_dests = 0; in_router_block = 0
        cur_strategy = $0; gsub(/^[[:space:]]+strategy:[[:space:]]*/, "", cur_strategy); gsub(/[[:space:]]*$/, "", cur_strategy)
        next
    }
    in_defs && cur_id != "" && /^[[:space:]]+io:[[:space:]]*$/ { in_io_block = 1; in_router_block = 0; next }
    in_defs && cur_id != "" && /^[[:space:]]+router:[[:space:]]*$/ { in_io_block = 0; in_io_dests = 0; in_router_block = 1; next }
    in_defs && in_router_block && /^[[:space:]]+timeout_s:/ {
        v = $0; gsub(/^[[:space:]]+timeout_s:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_rt = v; next
    }
    in_defs && in_router_block && /^[[:space:]]+max_turns:/ {
        v = $0; gsub(/^[[:space:]]+max_turns:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_rmt = v; next
    }
    in_defs && in_router_block && /^[[:space:]]+max_iterations:/ {
        v = $0; gsub(/^[[:space:]]+max_iterations:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_rmi = v; next
    }
    in_defs && in_router_block && /^[[:space:]]+retries:/ {
        v = $0; gsub(/^[[:space:]]+retries:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_rre = v; next
    }
    in_defs && in_router_block && /^[[:space:]]+[a-z_]+:/ { next }
    in_defs && in_io_block && /^[[:space:]]+destinations:/ {
        dest_line = $0
        if (dest_line ~ /\[/) {
            sub(/^[^[]*\[/, "", dest_line)
            sub(/\].*$/, "", dest_line)
            gsub(/[[:space:]]/, "", dest_line)
            cur_io_dests = dest_line
            in_io_dests = 0
        } else { in_io_dests = 1 }
        next
    }
    in_defs && in_io_block && /^[[:space:]]+tail_lines:/ {
        v = $0; gsub(/^[[:space:]]+tail_lines:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_io_tail = v; in_io_dests = 0; next
    }
    in_defs && in_io_block && /^[[:space:]]+redact:/ {
        v = $0; gsub(/^[[:space:]]+redact:[[:space:]]*/, "", v); gsub(/[[:space:]]*$/, "", v); cur_io_redact = v; in_io_dests = 0; next
    }
    END { flush_def() }
    ' "$file"
}
