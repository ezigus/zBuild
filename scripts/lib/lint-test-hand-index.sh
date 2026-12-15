#!/usr/bin/env bash
# scripts/lib/lint-test-hand-index.sh — a test hands a stage its input index
# only as the engine's own writer makes it (_inputs_stage_env, through
# zb_test_index_dir / zb_test_stage_index in tests/lib/record-fixtures.sh),
# never written by hand (ADR-077). A hand-written index holds what its author
# assumed: output names no stage file declares, paths no run keeps, records the
# writer would not list. There is one way to make one, and no line excuses it:
# a test that needs a damaged input damages the writer's output after it is made.
#
# Refused, in any .sh under tests/ or a plugin's tests/ (comments aside):
#   a JSON literal  "inputs":{        a jq key   inputs: {
#   an index patched in place          .inputs.x = …  (|=, +=)
#
# Usage: bash scripts/lib/lint-test-hand-index.sh [root]   (default: the repo)
# Exit:  0 = clean; 1 = at least one offending line.
set -euo pipefail
_LHI_ROOT="${1:-$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)}"
_LHI_RE='"inputs"[[:space:]]*:[[:space:]]*\{|(^|[^."A-Za-z_$])inputs[[:space:]]*:[[:space:]]*\{|\.inputs(\.[A-Za-z_]+|\[[^]]*\])*[[:space:]]*(\+=|\|=|=[^=])'
_bad=0
while IFS= read -r -d '' f; do
    [[ "$f" == */legacy-DoNotUse/* ]] && continue
    _n=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        _n=$((_n + 1))
        [[ "$line" =~ ^[[:space:]]*# ]] && continue
        if [[ "$line" =~ $_LHI_RE ]]; then
            echo "lint-test-hand-index: ${f#"$_LHI_ROOT"/}:$_n writes an input index by hand — make it with zb_test_stage_index or zb_test_index_dir (the engine's own writer), so the test holds what a run hands on" >&2
            _bad=$((_bad + 1))
        fi
    done < "$f"
done < <(find "$_LHI_ROOT/tests" "$_LHI_ROOT/plugins" -path '*/tests/*' -name '*.sh' -print0 2>/dev/null)
[[ $_bad -eq 0 ]] || exit 1
exit 0
