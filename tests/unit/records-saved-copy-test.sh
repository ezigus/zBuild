#!/usr/bin/env bash
# tests/unit/records-saved-copy-test.sh — each time the run saves its state,
# the records files are kept as a saved copy (#2677 R6, ADR-077 §9, decided
# with the user 2026-12-04).
#
# Why: an id reaches people only once saved output holds it, so a run killed
# before its state was saved never shows an id the next run gives again. The
# saved state lives in a git branch; the status comment needs it as files.
#
# S1 [change] a save that lands (saved, or unchanged: the branch holds it)
#             copies every <name>-records.json of the outputs to <state>/saved
# S2 [change] a save that fails copies nothing: the saved copy is the last
#             one that landed
# S3 [change] the saved copy is outside the outputs, so it never changes what
#             the next save holds (no save of its own each time)
# S4 [change] a saved copy that already holds the records file as it is is
#             not written again: no process for it (ADR-065)
# S5 [change] (audit C2, ADR-077) the records files saved are the run's —
#             the outputs a stage of the run declares records.json@2 — never
#             any file named *-records.json
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../core/state/artifact-persist.sh
source "$REPO_ROOT/core/state/artifact-persist.sh"
# shellcheck source=../../scripts/lib/record-file.sh
source "$REPO_ROOT/scripts/lib/record-file.sh"
print_test_header "records kept as a saved copy each time the run saves (#2677)"
setup_test_env "records-saved-copy"
_ID="$(zb_test_issue)"
fx="$TEST_TEMP_DIR/repo"; mkdir -p "$fx"
( cd "$fx" && git init -q -b main && git config user.email t@t.t && git config user.name t \
    && echo code > app.txt && git add app.txt && git commit -q -m base ) >/dev/null 2>&1
SD="$fx/state"; mkdir -p "$SD/artifacts"
export ZBUILD_RUN_ID=r ZBUILD_STAGE_TRY=1
# The run's stages, so its records files are known (audit C2: never any *-records.json).
export ZBUILD_INPUTS_FLOW="test"
zb_rec_new_v _id "$SD/artifacts/test-records.json" test finding TEGUAR "first"
printf '{"x":1}\n' > "$SD/artifacts/plan.json"

# ── S1 ───────────────────────────────────────────────────────────────────────
_artifact_persist_snapshot "$SD" "$_ID" "$fx"; _rc=$?
assert_eq "[S1] a save that lands keeps each records file as a saved copy" "0|saved|yes|no" \
    "$_rc|$_ARTIFACT_PERSIST_LAST_STATUS|$(cmp -s "$SD/artifacts/test-records.json" "$SD/saved/test-records.json" && echo yes || echo no)|$([[ -e "$SD/saved/plan.json" ]] && echo yes || echo no)"
zb_rec_new_v _id "$SD/artifacts/test-records.json" test finding TEGUAR "second"
_artifact_persist_snapshot "$SD" "$_ID" "$fx"
# A resumed run's first save is unchanged and it has no saved copy yet.
mv "$SD/saved" "$SD/saved.earlier"
_artifact_persist_snapshot "$SD" "$_ID" "$fx"
assert_eq "[S1] ...and so does one the branch already holds (unchanged), with no copy before it" "unchanged|2" \
    "$_ARTIFACT_PERSIST_LAST_STATUS|$(jq '.records | length' "$SD/saved/test-records.json" 2>/dev/null)"

# ── S2 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$SD/artifacts/test-records.json" test finding TEGUAR "third"
_artifact_persist_snapshot "$SD" "$_ID" "$TEST_TEMP_DIR/no-repo"; _rc=$?
assert_eq "[S2] a save that fails copies nothing: the saved copy is the last that landed" "1|2" \
    "$_rc|$(jq '.records | length' "$SD/saved/test-records.json")"

# ── S3 ───────────────────────────────────────────────────────────────────────
assert_eq "[S3] the saved copy is outside the outputs" "no" "$([[ -e "$SD/artifacts/saved" ]] && echo yes || echo no)"
_artifact_persist_snapshot "$SD" "$_ID" "$fx"; _artifact_persist_snapshot "$SD" "$_ID" "$fx"
assert_eq "[S3] ...so a save with nothing new is unchanged, not a save of its own" "unchanged" "$_ARTIFACT_PERSIST_LAST_STATUS"

# ── S4 ───────────────────────────────────────────────────────────────────────
_artifact_persist_keep_saved "$SD"
_np="$TEST_TEMP_DIR/logged"; mkdir -p "$_np"; _mvl="$TEST_TEMP_DIR/mv.log"; : > "$_mvl"
printf '#!/usr/bin/env bash\necho mv >> "%s"\nexec /bin/mv "$@"\n' "$_mvl" > "$_np/mv"; chmod +x "$_np/mv"
( PATH="$_np:$PATH"; _artifact_persist_keep_saved "$SD" )
assert_eq "[S4] a saved copy already the same is not written again: no mv runs" "0|yes" \
    "$(wc -l < "$_mvl" | tr -d ' ')|$(cmp -s "$SD/artifacts/test-records.json" "$SD/saved/test-records.json" && echo yes || echo no)"

# ── S5 ───────────────────────────────────────────────────────────────────────
zb_rec_new_v _id "$SD/artifacts/stray-records.json" test finding TEGUAR "stray"
( export ZBUILD_INPUTS_FLOW="test"; _artifact_persist_keep_saved "$SD" )
assert_eq "[S5] a *-records.json no stage of the run declares is not saved" "no|yes" \
    "$([[ -e "$SD/saved/stray-records.json" ]] && echo yes || echo no)|$(cmp -s "$SD/artifacts/test-records.json" "$SD/saved/test-records.json" && echo yes || echo no)"

print_test_results
exit $((FAIL > 0))
