# tests/lib/bash-strings.awk — every string in a bash file, for the no-stage
# scan (ADR-067 §3): double- and single-quoted (across lines; $'...' is read as single-quoted), and
# heredoc bodies. Comments are left out, and so is every string a line that logs
# ends (error/warn/info/debug/emit_event, the stage's log via stage_io_begin/end,
# or stderr), and every string on a line marked `# not-model-facing` (the marker
# the plain-words lint reads), and a heredoc opened on such a line: no model is
# shown them. One string per record, its own newlines
# kept; records end with \036.
function flush() { if (buf != "") pend[++np] = buf; buf = "" }
BEGIN { st = 0 }   # 0 code, 1 dq, 2 sq, 3 heredoc
{
    line = $0
    if (st == 3) { t = line; sub(/^[\t]+/, "", t); if (t == tag) { st = 0; if (buf != "" && !hlog) printf "%s\036", buf; buf = ""; next } buf = buf line "\n"; next }
    if (st == 0 && line ~ /^[ \t]*#/) next
    # A line that logs: every string it ends, even one begun above it, is left out.
    logs = (line ~ /(^|[ \t;&|(])(error|warn|info|debug|emit_event|stage_io_begin|stage_io_end)[ \t]+["$-]/ || line ~ />&2/ || line ~ /# not-model-facing/)
    n = length(line); hd = ""
    for (i = 1; i <= n; i++) {
        c = substr(line, i, 1)
        if (st == 0) {
            if (c == "#" && (i == 1 || substr(line, i-1, 1) ~ /[ \t]/)) break
            if (c == "\\") { i++; continue }
            if (c == "\"") { st = 1; continue }
            if (c == "'") { st = 2; continue }
            if (c == "<" && substr(line, i, 2) == "<<" && substr(line, i, 3) != "<<<") {
                rest = substr(line, i+2); if (match(rest, /^-?[ ]*['"]?[A-Za-z_][A-Za-z0-9_]*['"]?/)) { hd = substr(rest, RSTART, RLENGTH); gsub(/[-'" ]/, "", hd) }
            }
        } else if (st == 1) {
            if (c == "\\") { buf = buf substr(line, i+1, 1); i++; continue }
            if (c == "\"") { st = 0; flush(); continue }
            buf = buf c
        } else if (st == 2) {
            if (c == "'") { st = 0; flush(); continue }
            buf = buf c
        }
    }
    if (st == 1 || st == 2) buf = buf "\n"
    if (st == 0 && hd != "") { tag = hd; st = 3; hlog = logs }
    for (k = 1; k <= np; k++) if (!logs) printf "%s\036", pend[k]
    np = 0
}
END { flush(); for (k = 1; k <= np; k++) printf "%s\036", pend[k] }
