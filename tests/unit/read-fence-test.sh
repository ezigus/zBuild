#!/usr/bin/env bash
# tests/unit/read-fence-test.sh — a stage's file reads (Read, Grep, Glob) stay
# inside the places the call may read (#2660, ADR-003 §4, ADR-004).
#
# The hook runs for real, with the command the router writes into the call's
# settings; only claude is stood in for (tests/lib/read-fence-fixture.sh).
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../lib/read-fence-fixture.sh
source "$REPO_ROOT/tests/lib/read-fence-fixture.sh"
print_test_header "a stage's file reads stay inside its places (#2660)"
setup_test_env "read-fence"
zb_rf_setup

_dec() { jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<< "${1:-{\}}" 2>/dev/null || echo allow; }
_why() { jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<< "${1:-{\}}" 2>/dev/null; }
_rd() { jq -cn --arg f "$1" '{file_path:$f}'; }
_gp() { jq -cn --arg p "$1" '{pattern:"x", path:$p}'; }
_pat() { jq -cn --arg p "$1" '{pattern:$p}'; }

# No folder or file asked for below is named "outside" (RF_OUT is "elsewhere"),
# so a reason that echoes the path cannot supply that word. A place counts as
# named only where it stands alone: an echoed path under it goes on with "/".
_AFTER_PLACE='($|[^[:alnum:]_/.-]|\.($|[[:space:]]))'
_names() { [[ "$1" =~ "$2"$_AFTER_PLACE ]] && echo named || echo "not named in: $1"; }

# _refused <full tag> <label> <hook answer> — refused, saying in plain words that the
# path is outside the places the call may read, and naming them.
_refused() {
    local why; why="$(_why "$3")"
    assert_eq "$1 $2: refused" "deny" "$(_dec "$3")"
    assert_contains "$1 $2: told it is outside" "$why" "outside"
    assert_eq "$1 $2: the repository is named" "named" "$(_names "$why" "$RF_R")"
    assert_eq "$1 $2: the stage scratch is named" "named" "$(_names "$why" "$RF_SCRATCH")"
    assert_eq "$1 $2: the old copy is named" "named" "$(_names "$why" "$TOLD_COPY")"
    assert_eq "$1 $2: the notes file is named" "named" "$(_names "$why" "$TOLD_NOTES")"
}

# Links: from inside the repository to outside it, and one that stays inside.
echo "o" > "$RF_OUT/o.sh"
ln -s "$RF_OUT/file.txt" "$RF_R/out-link"
ln -s "$RF_R/out-link" "$RF_R/out-link2"
ln -s "../elsewhere/file.txt" "$RF_R/out-rel-link"
ln -s "$RF_OUT" "$RF_R/out-dir"
ln -s "$RF_R/scripts/a.sh" "$RF_R/in-link"
mkdir -p "$RF_T/repo-other"; echo x > "$RF_T/repo-other/f"

# The refused calls are of a run that has an old copy and a notes file, so a
# reason naming the places has all of them to name.
W="$(zb_rf_plugin writer 'read-files, edit-files, run-commands')"
export ZBUILD_STATE_DIR="$RF_T/state-told"
mkdir -p "$ZBUILD_STATE_DIR/artifacts/notes"
# shellcheck source=../../scripts/lib/judge.sh
source "$REPO_ROOT/scripts/lib/judge.sh"
TOLD_COPY=""; judge_base_dir_v TOLD_COPY "$RF_R"
TOLD_NOTES=""; stage_notes_path_v TOLD_NOTES "$ZBUILD_STATE_DIR" writer
echo n > "$TOLD_NOTES"
assert_file_exists "[#2660/DSABSL-2] the refused call's run has an old copy" "$TOLD_COPY/scripts/a.sh"
H="$(zb_rf_pre "$W")"
unset ZBUILD_STATE_DIR

# ── DSABSL ──────────────────────────────────────────────────────────────────
# Given — a call with read-files, its repository one of its places
# When — the model asks to Read an absolute path outside the places
# Then — refused, and told why
_refused "[#2660/DSABSL-2]" "Read /etc/hosts" "$(zb_rf_ask "$H" Read "$(_rd /etc/hosts)")"
_refused "[#2660/DSABSL-2]" "Read a sibling whose name begins with the repository's" "$(zb_rf_ask "$H" Read "$(_rd "$RF_T/repo-other/f")")"

# ── DSTILD ──────────────────────────────────────────────────────────────────
# Given — a call with read-files
# When — the model asks to Read a ~ path outside the places
# Then — refused, and told why
# shellcheck disable=SC2088  # the hook, not this shell, reads ~
_refused "[#2660/DSTILD-2]" "Read ~/.config/gh/hosts.yml" "$(zb_rf_ask "$H" Read "$(_rd '~/.config/gh/hosts.yml')")"

# ── DSDOTS ──────────────────────────────────────────────────────────────────
# Given — a call with read-files
# When — the model asks to Read a path that climbs out of the repository with ..
# Then — refused, and told why
_refused "[#2660/DSDOTS-2]" "Read <repo>/../elsewhere/file.txt" "$(zb_rf_ask "$H" Read "$(_rd "$RF_R/../elsewhere/file.txt")")"
_refused "[#2660/DSDOTS-2]" "Read scripts/../../elsewhere/file.txt" "$(zb_rf_ask "$H" Read "$(_rd scripts/../../elsewhere/file.txt)")"

# ── DSLINK ──────────────────────────────────────────────────────────────────
# Given — a link inside the repository resolving outside every place
# When — the model asks to Read it
# Then — refused, and told why
for _l in out-link out-link2 out-rel-link out-dir/file.txt; do
    _refused "[#2660/DSLINK-2]" "Read the link $_l" "$(zb_rf_ask "$H" Read "$(_rd "$RF_R/$_l")")"
done

# ── DSGREP DSGRTI DSGRDD DSGRLK ─────────────────────────────────────────────
# Given — a call with read-files
# When — the model asks to Grep a folder outside the places
# Then — refused, and told why
_refused "[#2660/DSGREP-2]" "Grep /etc" "$(zb_rf_ask "$H" Grep "$(_gp /etc)")"
# shellcheck disable=SC2088
_refused "[#2660/DSGRTI-2]" "Grep ~/.config" "$(zb_rf_ask "$H" Grep "$(_gp '~/.config')")"
_refused "[#2660/DSGRDD-2]" "Grep <repo>/../elsewhere" "$(zb_rf_ask "$H" Grep "$(_gp "$RF_R/../elsewhere")")"
_refused "[#2660/DSGRLK-2]" "Grep a link to a folder outside" "$(zb_rf_ask "$H" Grep "$(_gp "$RF_R/out-dir")")"

# ── DSGLOB DSGBTI DSGBDD DSGBLK DSGBPT ──────────────────────────────────────
# Given — a call with read-files
# When — the model asks to Glob outside the places, by folder or by pattern
# Then — refused, and told why
_gl() { jq -cn --arg p "$1" '{pattern:"*", path:$p}'; }
_refused "[#2660/DSGLOB-2]" "Glob in /etc" "$(zb_rf_ask "$H" Glob "$(_gl /etc)")"
# shellcheck disable=SC2088
_refused "[#2660/DSGBTI-2]" "Glob in ~/.config" "$(zb_rf_ask "$H" Glob "$(_gl '~/.config')")"
_refused "[#2660/DSGBDD-2]" "Glob in <repo>/../elsewhere" "$(zb_rf_ask "$H" Glob "$(_gl "$RF_R/../elsewhere")")"
_refused "[#2660/DSGBLK-2]" "Glob in a link to a folder outside" "$(zb_rf_ask "$H" Glob "$(_gl "$RF_R/out-dir")")"
_refused "[#2660/DSGBPT-2]" "Glob pattern /etc/*" "$(zb_rf_ask "$H" Glob "$(_pat '/etc/*')")"
# shellcheck disable=SC2088
_refused "[#2660/DSGBPT-2]" "Glob pattern ~/.config/**" "$(zb_rf_ask "$H" Glob "$(_pat '~/.config/**')")"
_refused "[#2660/DSGBPT-2]" "Glob pattern ../elsewhere/*" "$(zb_rf_ask "$H" Glob "$(_pat '../elsewhere/*')")"
_refused "[#2660/DSGBPT-2]" "Glob pattern climbing from its folder" \
    "$(zb_rf_ask "$H" Glob "$(jq -cn --arg p "$RF_R/scripts" '{pattern:"../../elsewhere/*", path:$p}')")"
# What comes before the first wildcard is inside the places: it climbs out after
# it, or one brace branch names an outside path
# shellcheck disable=SC2088
for _p in '*/../../elsewhere/*' 'scripts/*/../../../elsewhere/*' '{/etc/*,scripts/*}' \
    '{scripts/*,/etc/*}' '{scripts/*,~/.config/*}'; do
    _refused "[#2660/DSGBPT-2]" "Glob pattern $_p" "$(zb_rf_ask "$H" Glob "$(_pat "$_p")")"
done

# ── DSABSL DSDOTS DSGREP DSGRDD DSGLOB DSGBDD DSGBPT: shifted fields ────────
# Given — a call with read-files, and a text of the model's holding a character
# that could split the hook's fields, each time followed by a folder deep inside
# the repository (from there ".." stays inside), to move the path or the call's
# folder the hook judges
_deep="$RF_R/plugins/agent/x/tests"
# _split <char code> <input json> <key> — that text, added to the end of <key>
_split() {
    jq -c --argjson c "$1" --arg d "$_deep" --arg k "$3" \
        '([$c] | implode) as $s | .[$k] = ((.[$k] // "x") + ([range(8) | $s + $d] | add))' <<< "$2"
}
_CODES="0 9 10 28 29 30 31"
_shift() {  # <full tag> <label> <tool> <input json> <key>...
    local tag="$1" label="$2" tool="$3" in="$4" k c; shift 4
    for k in "$@"; do
        for c in $_CODES; do
            assert_eq "$tag $label, character $c in $k: refused" "deny" \
                "$(_dec "$(zb_rf_ask "$H" "$tool" "$(_split "$c" "$in" "$k")")")"
        done
    done
}
# When — the model asks to Read, Grep or Glob outside the places with it
# Then — still refused
_shift "[#2660/DSABSL-2]" "Read /etc/hosts" Read "$(_rd /etc/hosts)" pattern command model query url
_shift "[#2660/DSDOTS-2]" "Read ../elsewhere/file.txt" Read "$(_rd ../elsewhere/file.txt)" pattern command model query url
_shift "[#2660/DSGREP-2]" "Grep /etc" Grep "$(_gp /etc)" pattern glob
_shift "[#2660/DSGRDD-2]" "Grep ../elsewhere" Grep "$(_gp ../elsewhere)" pattern glob
_shift "[#2660/DSGLOB-2]" "Glob in /etc" Glob "$(_gl /etc)" pattern
_shift "[#2660/DSGBDD-2]" "Glob in ../elsewhere" Glob "$(_gl ../elsewhere)" pattern
_shift "[#2660/DSGBPT-2]" "Glob pattern ../elsewhere/*" Glob "$(_pat '../elsewhere/*')" pattern
# Any other control character could be the one the fields are joined with. The
# path is relative and climbs out: only there does a moved folder change the answer
_CODES="1 2 3 4 5 6 7 8 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 127"
_shift "[#2660/DSDOTS-2]" "Read ../elsewhere/file.txt" Read "$(_rd ../elsewhere/file.txt)" pattern
_shift "[#2660/DSGRDD-2]" "Grep ../elsewhere" Grep "$(_gp ../elsewhere)" pattern
_shift "[#2660/DSGBDD-2]" "Glob in ../elsewhere" Glob "$(_gl ../elsewhere)" pattern

# ── DSEVRY ──────────────────────────────────────────────────────────────────
# Given — a call whose only tool word is read-files, no old copy, no token
_only="$(zb_rf_plugin onlyread 'read-files')"
# When — the router makes the call: a single call, and a loop call
_h="$(zb_rf_pre "$_only")"
# Then — the hook it is given refuses /etc/hosts
assert_eq "[#2660/DSEVRY-2] a single call's hook refuses /etc/hosts" "deny" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd /etc/hosts)")")"
echo /etc/hosts > "$RF_MOCK/read-path"; rm -f "$RF_MOCK/calls" "$RF_MOCK"/decision-*
zb_rf_loop "$_only" || true
assert_file_exists "[#2660/DSEVRY-2] the loop call asked to read" "$RF_MOCK/decision-1"
assert_eq "[#2660/DSEVRY-2] a loop call's hook refuses /etc/hosts" "deny" "$(_dec "$(cat "$RF_MOCK/decision-1" 2>/dev/null)")"
# Cleanup
rm -f "$RF_MOCK/read-path"

# ── DSINSD DSGRIN DSGLIN ────────────────────────────────────────────────────
# Given — a call with read-files
# When — the model asks to Read, Grep or Glob inside the repository
# Then — allowed
for _p in "$RF_R/scripts/a.sh" scripts/a.sh "$RF_R/scripts/../scripts/a.sh" "$RF_R/in-link" "$RF_R/no-such-file"; do
    assert_eq "[#2660/DSINSD-2] Read $_p" "allow" "$(_dec "$(zb_rf_ask "$H" Read "$(_rd "$_p")")")"
done
for _p in "$RF_R" "$RF_R/scripts" scripts; do
    assert_eq "[#2660/DSGRIN-2] Grep $_p" "allow" "$(_dec "$(zb_rf_ask "$H" Grep "$(_gp "$_p")")")"
done
assert_eq "[#2660/DSGRIN-2] Grep with no folder: the working folder" "allow" "$(_dec "$(zb_rf_ask "$H" Grep '{"pattern":"x"}')")"
assert_eq "[#2660/DSGLIN-2] Glob in a repository folder" "allow" "$(_dec "$(zb_rf_ask "$H" Glob "$(_gl "$RF_R/scripts")")")"
for _p in '**/*.sh' "$RF_R/scripts/*.sh"; do
    assert_eq "[#2660/DSGLIN-2] Glob pattern $_p" "allow" "$(_dec "$(zb_rf_ask "$H" Glob "$(_pat "$_p")")")"
done

# ── DSSCGR DSSCGL ───────────────────────────────────────────────────────────
# Given — a call with read-files and no GitHub token, its stage scratch outside
# the repository
mkdir -p "$RF_SCRATCH/sub" "$RF_T/scratch-other"
echo x > "$RF_SCRATCH/sub/f.txt"; echo x > "$RF_T/scratch-other/f.txt"
_h="$(zb_rf_pre "$W")"
# When — the model asks to Grep, or to Glob in, the stage scratch folder
# Then — allowed; a sibling folder whose name begins with the scratch's is not
# (an outside path, DSGREP and DSGLOB)
for _p in "$RF_SCRATCH" "$RF_SCRATCH/sub"; do
    assert_eq "[#2660/DSSCGR-2] Grep $_p" "allow" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$_p")")")"
    assert_eq "[#2660/DSSCGL-2] Glob in $_p" "allow" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_gl "$_p")")")"
done
assert_eq "[#2660/DSSCGL-2] Glob pattern naming the scratch" "allow" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_pat "$RF_SCRATCH/*")")")"
assert_eq "[#2660/DSGREP-2] Grep a sibling of the scratch" "deny" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$RF_T/scratch-other")")")"
assert_eq "[#2660/DSGLOB-2] Glob in a sibling of the scratch" "deny" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_gl "$RF_T/scratch-other")")")"

# ── DSOWNF ──────────────────────────────────────────────────────────────────
# Given — a stage call whose notes file and reply file lie outside the repository
export ZBUILD_STATE_DIR="$RF_T/state-own"
mkdir -p "$ZBUILD_STATE_DIR/artifacts/notes"
_notes=""; stage_notes_path_v _notes "$ZBUILD_STATE_DIR" writer
echo n > "$_notes"; echo r > "$RF_SCRATCH/writer-reply.txt"
_h="$(zb_rf_pre "$W")"
# When — the model asks to Read one of them
# Then — allowed
assert_eq "[#2660/DSOWNF-2] its notes file" "allow" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$_notes")")")"
assert_eq "[#2660/DSOWNF-2] its reply file, in the stage scratch" "allow" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$RF_SCRATCH/writer-reply.txt")")")"
# ── DSNTGR DSNGRP ──────────────────────────────────────────────────────────────────
# Given — the same call, its notes file outside the repository, beside another
# stage's notes file
echo n > "${_notes%/*}/other-stage.md"
# When — the model asks to Grep its notes file
# Then — allowed; the other stage's notes and the folder holding both are not
assert_eq "[#2660/DSNGRP-1] Grep its notes file" "allow" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$_notes")")")"
assert_eq "[#2660/DSNTGR-2] Grep another stage's notes" "deny" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "${_notes%/*}/other-stage.md")")")"
assert_eq "[#2660/DSNTGR-2] Grep the notes folder" "deny" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "${_notes%/*}")")")"
# Cleanup
unset ZBUILD_STATE_DIR

# ── DSCOPY DSGRCP DSGLCP ────────────────────────────────────────────────────
# Given — a run holding the copy of the code from before the change, and calls
# with read-files that are not given the copy by name: a judge's and writing ones
export ZBUILD_STATE_DIR="$RF_T/state-copy"
mkdir -p "$ZBUILD_STATE_DIR/artifacts"
COPY=""; judge_base_dir_v COPY "$RF_R"
assert_file_exists "[#2660/DSCOPY-2] the run holds the copy" "$COPY/scripts/a.sh"
for _words in 'read-files, read-git' 'read-files' 'read-files, edit-files, run-commands' \
    'read-files, edit-files' 'read-files, run-commands'; do
    _h="$(zb_rf_pre "$(zb_rf_plugin build "$_words")")"
    # When — that call's model asks to Read a file in the copy
    # Then — allowed
    assert_eq "[#2660/DSCOPY-2] a call with $_words reads the copy" "allow" \
        "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$COPY/scripts/a.sh")")")"
done
# Given — build's writing call, not given the copy by name
_h="$(zb_rf_pre "$(zb_rf_plugin build 'read-files, edit-files, run-commands')")"
# When — its model asks to Grep, or to Glob in, a folder in the copy
# Then — allowed
assert_eq "[#2660/DSGRCP-2] build's call searches the copy" "allow" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$COPY/scripts")")")"
assert_eq "[#2660/DSGLCP-2] build's call lists the copy" "allow" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_gl "$COPY/scripts")")")"
# Given — the same call in a run whose state folder holds no copy
export ZBUILD_STATE_DIR="$RF_T/state-nocopy"
mkdir -p "$ZBUILD_STATE_DIR/artifacts"
_h="$(zb_rf_pre "$(zb_rf_plugin build 'read-files, edit-files, run-commands')")"
# When — its model asks to Read, Grep or Glob where the copy would be
# Then — refused: there is no copy to make a place of
_nc="$ZBUILD_STATE_DIR/${COPY#"$RF_T/state-copy/"}"
assert_eq "[#2660/DSCOPY-2] with no copy, a read there is refused" "deny" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$_nc/scripts/a.sh")")")"
assert_eq "[#2660/DSGRCP-2] with no copy, a search there is refused" "deny" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$_nc/scripts")")")"
assert_eq "[#2660/DSGLCP-2] with no copy, a listing there is refused" "deny" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_gl "$_nc/scripts")")")"
# Cleanup
export ZBUILD_STATE_DIR="$RF_T/state-copy"

# ── DSTEST DSGRTF DSGLTF ────────────────────────────────────────────────────
# Given — test-author's call: given the copy, and with it the test folders
_h="$(ZBUILD_ROUTE_BASE_CODE="$COPY" zb_rf_pre "$(zb_rf_plugin author 'read-files, edit-files, run-commands')")"
# When — the model reads, searches or lists a test folder
# Then — allowed
for _p in tests/unit/a-test.sh plugins/agent/x/tests/b-test.sh; do
    assert_eq "[#2660/DSTEST-2] reads $_p" "allow" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$RF_R/$_p")")")"
done
assert_eq "[#2660/DSGRTF-2] searches the tests" "allow" "$(_dec "$(zb_rf_ask "$_h" Grep "$(_gp "$RF_R/tests")")")"
assert_eq "[#2660/DSGLTF-2] lists the tests" "allow" "$(_dec "$(zb_rf_ask "$_h" Glob "$(_gl "$RF_R/tests")")")"
# Given — the same call, which test-author's working-copy rule holds to the test
# folders
# When — its model asks to Read another file of the repository
# Then — that rule still refuses it: inside the repository is not enough
assert_eq "[#2660/DSINSD-2] a call held to the test folders: the working copy is refused" "deny" \
    "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "$RF_R/scripts/a.sh")")")"
# Cleanup
unset ZBUILD_STATE_DIR

# ── DSCLOS ──────────────────────────────────────────────────────────────────
# Given — the call's hook, in a tree with no definition of what a secret is
mkdir -p "$RF_T/nopat/core" "$RF_T/nopat/scripts"
cp -R "$REPO_ROOT/core/router" "$RF_T/nopat/core/"; cp -R "$REPO_ROOT/scripts/lib" "$RF_T/nopat/scripts/"
_broken="${H//"$REPO_ROOT/core/router/tool-hook.sh"/"$RF_T/nopat/core/router/tool-hook.sh"}"
assert_contains "[#2660/DSCLOS-2] the hook under test is the tree's copy" "$_broken" "$RF_T/nopat/"
assert_eq "[#2660/DSCLOS-2] with the definitions there, the read passes" "allow" \
    "$(_dec "$(zb_rf_ask "$_broken" Read "$(_rd "$RF_R/scripts/a.sh")")")"
rm "$RF_T/nopat/scripts/lib/secret-patterns.sh"
# When — the model asks to Read a file of the repository
_o="$(zb_rf_ask "$_broken" Read "$(_rd "$RF_R/scripts/a.sh")")"
# Then — refused, saying why
assert_eq "[#2660/DSCLOS-2] the read is refused" "deny" "$(_dec "$_o")"
assert_contains "[#2660/DSCLOS-2] ...saying the secret check is missing" "$(_why "$_o")" "secret"

# ── the token folder rule, unchanged ───────────────────────────────────────────────────────────
# Given — a call with a GitHub token folder inside its stage scratch
GH_TOKEN="gh""p_$(printf 'a%.0s' {1..36})"; export GH_TOKEN   # made at run time
_h="$(zb_rf_pre "$(zb_rf_plugin lookup 'read-files, read-github')")"
assert_file_exists "the router wrote the token file" "$RF_SCRATCH/.zb-gh/token"
# When — the model reads the token file, or searches a folder holding it
_o="$(zb_rf_ask "$_h" Read "$(_rd "$RF_SCRATCH/.zb-gh/token")")"
# Then — refused as the token folder's
assert_eq "the token file is refused" "deny" "$(_dec "$_o")"
assert_contains "...as the token's" "$(_why "$_o")" "GitHub token"
_o="$(zb_rf_ask "$_h" Grep "$(_gp "$RF_SCRATCH")")"
assert_eq "a search of a folder holding the token folder is refused" "deny" "$(_dec "$_o")"
assert_contains "...as reaching the token folder" "$(_why "$_o")" "GitHub token"
# Cleanup
unset GH_TOKEN

# ── the web secret check, unchanged ───────────────────────────────────────────────────────────
# Given — a call that may search and fetch from the web
_h="$(zb_rf_pre "$(zb_rf_plugin web 'read-files, web-search')")"
_key="AKI""A$(printf 'Q%.0s' {1..16})"
# When — it asks for a search or a fetch holding a secret
_o="$(zb_rf_ask "$_h" WebSearch "$(jq -cn --arg q "$_key leaked" '{query:$q}')")"
_f="$(zb_rf_ask "$_h" WebFetch "$(jq -cn --arg u "https://example.com/?k=$_key" '{url:$u, prompt:"x"}')")"
# Then — refused
assert_eq "the search is refused" "deny" "$(_dec "$_o")"
assert_eq "the fetch is refused" "deny" "$(_dec "$_f")"
# When — it asks for a search or a fetch that holds no secret
_o="$(zb_rf_ask "$_h" WebSearch '{"query":"bash set -u"}')"
_f="$(zb_rf_ask "$_h" WebFetch '{"url":"https://example.com/?k=docs","prompt":"x"}')"
# Then — allowed
assert_eq "a search with no secret is allowed" "allow" "$(_dec "$_o")"
assert_eq "a fetch with no secret is allowed" "allow" "$(_dec "$_f")"

# ── DSCOPY: design's call ──────────────────────────────────────────────────────────────────
# Given — design's writing call, run by design's own code, whose prompt names
# the copy of the code from before the change
_sent="$(
    # shellcheck disable=SC2030  # meant to stay in this subshell
    export ZBUILD_RUN_ID=rf ZBUILD_STAGE_TRY=1 ZBUILD_CURRENT_STAGE=design ZBUILD_STATE_DIR="$RF_T/state-design"
    A="$ZBUILD_STATE_DIR/artifacts"; mkdir -p "$A"
    # shellcheck source=../lib/intake-records-fixture.sh
    source "$REPO_ROOT/tests/lib/intake-records-fixture.sh"
    zb_test_stage_index "$ZBUILD_STATE_DIR/stage-inputs.json" \
        "intake_records=$(zb_test_requirements "$ZBUILD_STATE_DIR/req/artifacts" '{"requirements":[{"id":"RQWORK-1","text":"the docs say so"}]}')"
    export ZBUILD_STAGE_INPUTS="$ZBUILD_STATE_DIR/stage-inputs.json"
    # shellcheck source=../../plugins/agent/design/plugin.sh
    source "$REPO_ROOT/plugins/agent/design/plugin.sh" >/dev/null 2>&1
    set +e
    echo "$ZBUILD_STATE_DIR/base-code/scripts/a.sh" > "$RF_MOCK/read-path"
    rm -f "$RF_MOCK/calls" "$RF_MOCK"/decision-* "$RF_MOCK"/prompt-*
    printf 'scope: all\n' > "$ZBUILD_STATE_DIR/scope-manifest.md"
    # When — design's model asks to Read a file in that copy
    ZBUILD_ROUTER_TIMEOUT=600 _design_stage_run_inner "$ZBUILD_STATE_DIR/scope-manifest.md" "$A" >/dev/null 2>&1
    printf '%s' "$(cat "$RF_MOCK/decision-1" 2>/dev/null || echo no-call)"
)"
# Then — the read is allowed
assert_contains "[#2660/DSCOPY-2] design's prompt names the copy" "$(cat "$RF_MOCK/prompt-1" 2>/dev/null)" "$RF_T/state-design/base-code"
if [[ "$_sent" == no-call ]]; then assert_fail "[#2660/DSCOPY-2] design's call asked to read" "no call"
else assert_eq "[#2660/DSCOPY-2] design's writing call reads the copy" "allow" "$(_dec "$_sent")"; fi
# Cleanup
rm -f "$RF_MOCK/read-path"

# ── DSDOTS DSGRDD DSGBDD DSGBPT: a link, then .. ────────────────────────────
# Given — links whose .. lands elsewhere than the path's words say: out-dir
# (inside, to outside), RF_OUT/into (outside, to inside), deep (inside, deeper)
ln -s "$RF_R/scripts" "$RF_OUT/into"
ln -s "$RF_R/plugins/agent" "$RF_R/deep"
# When — the model asks to Read, Grep or Glob through one and then climbs
# Then — refused when either way of resolving it lands outside the places
for _p in "$RF_R/out-dir/../x" "$RF_OUT/into/../scripts/a.sh" "$RF_R/deep/../../scripts/a.sh"; do
    _refused "[#2660/DSDOTS-2]" "Read $_p" "$(zb_rf_ask "$H" Read "$(_rd "$_p")")"
    _refused "[#2660/DSGRDD-2]" "Grep $_p" "$(zb_rf_ask "$H" Grep "$(_gp "$_p")")"
    _refused "[#2660/DSGBDD-2]" "Glob in $_p" "$(zb_rf_ask "$H" Glob "$(_gl "$_p")")"
    _refused "[#2660/DSGBPT-2]" "Glob pattern $_p" "$(zb_rf_ask "$H" Glob "$(_pat "$_p")")"
done

# ── DSTILD DSABSL DSLINK: other forms of a path ─────────────────────────────
# Given — a call with read-files, and a link loop inside the repository
ln -s "$RF_R/loop-b" "$RF_R/loop-a"; ln -s "$RF_R/loop-a" "$RF_R/loop-b"
# When — the model asks for a ~user path, a path led by blanks, or the loop
# Then — refused
# shellcheck disable=SC2088
assert_eq "[#2660/DSTILD-2] Read ~root/.bashrc" "deny" "$(_dec "$(zb_rf_ask "$H" Read "$(_rd '~root/.bashrc')")")"
# shellcheck disable=SC2088
for _p in ' /etc/hosts' $'\t/etc/hosts' ' ~/.config/gh/hosts.yml'; do
    assert_eq "[#2660/DSABSL-2] Read a path led by a blank: '$_p'" "deny" "$(_dec "$(zb_rf_ask "$H" Read "$(_rd "$_p")")")"
done
assert_eq "[#2660/DSLINK-2] Read a link loop" "deny" "$(_dec "$(zb_rf_ask "$H" Read "$(_rd "$RF_R/loop-a")")")"

# ── DSDOTS DSINSD: the call's folder is not the hook's ───────────────────────
# _ask_from <call folder> <hook folder> <path> — a relative Read
_ask_from() {
    jq -cn --arg f "$3" --arg c "$1" '{tool_name:"Read", tool_input:{file_path:$f}, cwd:$c}' | ( cd "$2" && eval "$H" )
}
# Given — a call working in one folder while its hook runs in another
# When — the model asks to Read a relative path
# Then — judged from the call's folder
assert_eq "[#2660/DSDOTS-2] outside from the call's folder, inside from the hook's: refused" "deny" \
    "$(_dec "$(_ask_from "$RF_R" "$RF_R/plugins/agent/x/tests" ../elsewhere/file.txt)")"
assert_eq "[#2660/DSINSD-2] inside from the call's folder, outside from the hook's: allowed" "allow" \
    "$(_dec "$(_ask_from "$RF_R/scripts" "$RF_OUT" a.sh)")"

# ── DSCOPY DSGRCP DSGLCP: the copy made after an earlier call ────────────────
# Given — a call made, in this shell, before the run has its copy
# shellcheck disable=SC2031  # design's subshell changed only its own
export ZBUILD_STATE_DIR="$RF_T/state-late"
mkdir -p "$ZBUILD_STATE_DIR/artifacts"
_late="$(zb_rf_plugin build 'read-files, edit-files, run-commands')"
zb_rf_call "$_late" || true
_before="$(jq -r '.hooks.PreToolUse[0].hooks[0].command // ""' "$RF_MOCK/settings.json")"
_c2=""; judge_base_dir_v _c2 "$RF_R"
assert_eq "[#2660/DSCOPY-2] before the copy exists, its file is not a place" "deny" \
    "$(_dec "$(zb_rf_ask "$_before" Read "$(_rd "$_c2/scripts/a.sh")")")"
# When — the same stage calls again, and reads, searches and lists the copy
zb_rf_call "$_late" || true
_after="$(jq -r '.hooks.PreToolUse[0].hooks[0].command // ""' "$RF_MOCK/settings.json")"
# Then — allowed
assert_eq "[#2660/DSCOPY-2] a later call reads the copy" "allow" "$(_dec "$(zb_rf_ask "$_after" Read "$(_rd "$_c2/scripts/a.sh")")")"
assert_eq "[#2660/DSGRCP-2] a later call searches the copy" "allow" "$(_dec "$(zb_rf_ask "$_after" Grep "$(_gp "$_c2/scripts")")")"
assert_eq "[#2660/DSGLCP-2] a later call lists the copy" "allow" "$(_dec "$(zb_rf_ask "$_after" Glob "$(_gl "$_c2/scripts")")")"
# Cleanup
unset ZBUILD_STATE_DIR

# ── DSPTCH DSPTCF ───────────────────────────────────────────────────────────
# shellcheck source=../../scripts/lib/merge-base.sh
source "$REPO_ROOT/scripts/lib/merge-base.sh"
_h="$(zb_rf_pre "$(zb_rf_plugin judge 'read-files, read-git')")"
# _patched <tag> <repo> <patch> — the file the change's description names is in
# the stage scratch, holds the patch, and may be read by the call.
_patched() {
    # shellcheck disable=SC2034  # fp: filled by the call, not read
    local d="" fp="" named
    zbuild_change_files_v d fp "$3" "$2" 2>/dev/null
    named="$(grep -oE "$RF_SCRATCH/[A-Za-z0-9_./-]+" <<< "$d" || true)"
    named="${named%%$'\n'*}"; named="${named%.}"
    assert_contains "[#2660/$1] the file named lies in the stage scratch" "$named" "$RF_SCRATCH/"
    assert_eq "[#2660/$1] that file holds the round's patch" "$(cat "$3")" "$(cat "$named" 2>/dev/null)"
    assert_eq "[#2660/$1] the call may Read it" "allow" "$(_dec "$(zb_rf_ask "$_h" Read "$(_rd "${named:-$3}")")")"
}
# Given — no starting commit is known and the round's patch is not empty
_nb="$RF_T/nobase"; git init -q -b work "$_nb"
( cd "$_nb" && git config user.email t@t && git config user.name t && echo x > inc.sh && git add -A && git commit -qm only \
    && echo CHANGED_LINE_SENTINEL >> inc.sh )
_art="$RF_T/ptch/artifacts"; mkdir -p "$_art"
git -C "$_nb" diff HEAD > "$_art/diff.patch"
_base=""; zbuild_resolve_merge_base_v _base "$_nb"
assert_eq "[#2660/DSPTCH-3] no starting commit is known" "" "$_base"
# When — the change is described for a check call
# Then
_patched DSPTCH-3 "$_nb" "$_art/diff.patch"
# Given — the starting commit is known, no change is committed since it
_un="$RF_T/uncommitted"; git init -q -b main "$_un"
( cd "$_un" && git config user.email t@t && git config user.name t && echo x > inc.sh && git add -A && git commit -qm base \
    && git checkout -qb feature && echo UNCOMMITTED_LINE >> inc.sh )
_art2="$RF_T/ptch2/artifacts"; mkdir -p "$_art2"
git -C "$_un" diff HEAD > "$_art2/diff.patch"
zbuild_resolve_merge_base_v _base "$_un"
assert_eq "[#2660/DSPTCH-4] the starting commit is known" "$(git -C "$_un" rev-parse main)" "$_base"
# When — the change is described for a check call
# Then
_patched DSPTCH-4 "$_un" "$_art2/diff.patch"

# Given — the same patch, and a stage scratch that cannot be written (it would
# lie under a file)
: > "$RF_T/a-file"
export ZBUILD_STAGE_SCRATCH="$RF_T/a-file/scratch"
_d=""; _fp=""
# When — the change is described for the check call
zbuild_change_files_v _d _fp "$_art/diff.patch" "$_nb" 2>"$RF_T/ptch.stderr"
# Then
_NOCOPY='([Cc]ould not|[Cc]annot|[Ff]ailed)[^.]*cop|cop[^.]*(could not|cannot|failed)'
assert_contains_regex "[#2660/DSPTCF-2] the description says the patch could not be copied" "$_d" "$_NOCOPY"
# Any file to open, whatever its name or folder: an absolute path (the scratch
# folder and the repository themselves aside), a relative path to a file, or a
# patch's name. The changed files are listed bare (inc.sh).
_said_paths="$(tr -s '[:space:]"`()<>=,;'"'" '\n' <<< "$_d")"
_files=""
while IFS= read -r _p; do
    while [[ "$_p" == *[.:] ]]; do _p="${_p%?}"; done
    [[ "$_p" == "$ZBUILD_STAGE_SCRATCH" || "$_p" == "$_nb" ]] && continue
    if [[ "$_p" == /?* || "$_p" == */*.* || "$_p" == *?.patch || "$_p" == *?.diff ]]; then _files+="$_p "; fi
done <<< "$_said_paths"
assert_eq "[#2660/DSPTCF-2] it names no patch file to open" "" "$_files"
assert_contains "[#2660/DSPTCF-2] it lists the changed files" "$_d" "inc.sh"
if [[ "$_d" == *CHANGED_LINE_SENTINEL* ]]; then assert_fail "[#2660/DSPTCF-2] it holds none of the patch's changed lines" "$_d"
else assert_pass "[#2660/DSPTCF-2] it holds none of the patch's changed lines"; fi
assert_contains_regex "[#2660/DSPTCF-2] the run prints that the patch could not be copied" "$(cat "$RF_T/ptch.stderr")" "$_NOCOPY"
# Cleanup
export ZBUILD_STAGE_SCRATCH="$RF_SCRATCH"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
