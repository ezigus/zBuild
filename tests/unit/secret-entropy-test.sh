#!/usr/bin/env bash
# tests/unit/secret-entropy-test.sh — a credential's value counts as a secret
# when it is quoted, or when, unquoted, it looks random and is not a dotted name
# (ADR-004 §6): the generic rule the industry's scanners use (keyword, then a
# value whose entropy passes a threshold), so a line of code reading a value is
# no secret and a random token in an address or an env dump is one.
#
# EN1 [change] unquoted: a dotted name (`response.json_value`,
#     `process.env.GITHUB_TOKEN`) and a low-entropy word are neither flagged nor
#     masked, nor is a call or a subscript (`getPassword()`,
#     `app.config["KEY"]`); a random value is both, a key of hex or digits
#     alone too, and a short one with a repeated byte. Quoted, a value counts.
# EN2 [change] the drawing of records for people masks exactly what the shell
#     masks, value by value: the two never disagree
# EN3 [change] a value counts as code only when all of it is a name path: one
#     that only starts like one, and an assignment after it, are still judged
#     (a dotted value of letters and digits alone is read as code, as a
#     password of words is read as no secret: the rule's known limits)
# EN4 [change] a value is judged by its first 128 bytes, so its cost has a
#     bound: a random start followed by a long plain run still counts
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/secret-patterns.sh
source "$REPO_ROOT/scripts/lib/secret-patterns.sh"

print_test_header "a credential's value counts when quoted, or random and not code"
setup_test_env "secret-entropy"

# Joined at run time, so this file holds none of the shapes it tests; fixed,
# so every run judges the same values.
K="tok""en"
# A dotted name with a digit in it is still code; a random value with none is still a secret.
CODE=(response.json_value process.env.GITHUB_TOKEN self.cfg2.token args.v1_value instructions correcthorsebattery
    "getPassword()" "fetchApiKey();" "app.config[\"SECRET_KEY\"]" "settings.API_KEYS[\"openai\"]"
    'response.json\_value')   # escaped as markdown writes it: a name path once the backslash is out
RAND=("Hq7Zk2Mx""P9vLw4Rt8Nb3Yc" "q7xk2mpz""9lwr4tbn5h" "HqZkMxPv""LwRtNbYcJdGf" "sk-""qwhxkzpbmtvjrcdnlfgy"
    "106a15c8e4115591""0d426852995762c8" "d5dfeb5cf8dcff54""ebccedb39c1c07d3" "739204""815563" "Xk9mQ2vL""zX")

_m=""
# ── EN1 ──────────────────────────────────────────────────────────────────────
_bad=""
for _v in "${CODE[@]}"; do
    zbuild_mask_secrets_v _m "$K = $_v"
    [[ -z "$(zbuild_scan_secret_content "$K = $_v" || true)" && "$_m" == "$K = $_v" ]] || _bad+=" $_v"
done
assert_eq "[EN1] unquoted, a dotted name or a plain word is neither flagged nor masked" "" "${_bad# }"
_bad=""
for _v in "${RAND[@]}"; do
    zbuild_mask_secrets_v _m "x $K=$_v y"
    [[ "$(zbuild_scan_secret_content "$K=$_v" || true)" == credential_assignment && "$_m" == "x <secret> y" ]] || _bad+=" ${_v:0:5}"
done
assert_eq "[EN1] unquoted, a random value is flagged and masked" "" "${_bad# }"
assert_eq "[EN1] quoted, a value counts as it is" "credential_assignment" \
    "$(zbuild_scan_secret_content "$K = \"response.json_value\"" || true)"
assert_eq "[EN1] an empty value is no secret, to the shell or to the drawing" "1|false" \
    "$(zbuild_secret_value_counts "" && echo 0 || echo 1)|$(jq -rn "$_ZB_SECRET_CRED_JQ"' "" | credvalue' 2>/dev/null)"

# ── EN3 ──────────────────────────────────────────────────────────────────────
_P="Zq8kP2m""W9xaL4"
EN3=("Server=db1;$K=svc.acct;Pass""word=$_P" "$K=cfg.x;pass""word=\"$_P\"" "$K=cfg.x&pass""word=\"$_P\"" "secr""et=kX9.$_P#q")
_bad=""
for _v in "${EN3[@]}"; do
    zbuild_mask_secrets_v _m "$_v"
    [[ -n "$(zbuild_scan_secret_content "$_v" || true)" && "$_m" != *"$_P"* ]] || _bad+=" [${_v:0:12}]"
done
assert_eq "[EN3] a random value after a name-like start, or in an assignment after one, is flagged and masked" "" "${_bad# }"

# ── EN4 ──────────────────────────────────────────────────────────────────────
printf -v _run '%*s' 20000 ''; _LONG="${RAND[0]}${RAND[1]}${RAND[3]}${RAND[0]}${RAND[1]}${RAND[3]}${_run// /a}"
assert_eq "[EN4] a value is judged by its first 128 bytes" "credential_assignment" "$(zbuild_scan_secret_content "$K=$_LONG" || true)"

# ── EN2 ──────────────────────────────────────────────────────────────────────
zb_test_record_stages lens:RL:finding review_lenses:RL:finding,requirement
# shellcheck source=../../scripts/lib/record-render.sh
source "$REPO_ROOT/scripts/lib/record-render.sh"
export ZBUILD_RUN_ID="run-a" ZBUILD_STAGE_TRY=1
T="$(cd "$TEST_TEMP_DIR" && pwd)"; _i=0; _bad=""
# A value whose entropy is just over 3.5 bits a byte (3.50043): the two agree on it too.
_EDGE="cxbfae2dY1eg3b3hx1eb""Ycbx3fa33hha2ee2bbacaae2bcf"
# An assignment that starts inside a value that is no secret: both look again past its keyword.
_CHAIN="cfg.secr""et = \"Xk81#kQ!pL0m\""
# A value holding a key id and a plain tail: the whole value is masked, the tail too.
_AWST="AK""IAQWERTYUIOPASDFGHhunter22hunter22"
# A backslash inside a 20-character run: both judge the value with it taken out.
_BSL='AbCdEfGhIj\KlMnOpQrSt.Uv'
for _v in "${CODE[@]}" "${RAND[@]}" "\"response.json_value\"" "${EN3[@]}" "$_EDGE" "$_CHAIN" "$_AWST" "$_BSL"; do
    _f="$T/r$((++_i)).json"; mkdir -p "$T/saved-$_i"
    zb_rec_new_v _id "$_f" review_lenses finding RLVALU "set $K=$_v here" > /dev/null
    zbuild_mask_secrets_v _m "$K=$_v"
    for _w in markdown terminal; do
        _o="$(zb_rec_render_people "$T/saved-$_i" "$_w" "$_f" 2>/dev/null)"
        # Masked shows as <secret> (&lt;secret&gt; in markdown); shown, no such word.
        if [[ "$_m" == "$K=$_v" ]]; then [[ "$_o" != *"secret>"* && "$_o" != *"secret&gt;"* ]] || _bad+=" ${_v:0:6}($_w:masked)"
        else [[ "$_o" == *"secret>"* || "$_o" == *"secret&gt;"* ]] || _bad+=" ${_v:0:6}($_w:shown)"; fi
    done
done
assert_eq "[EN2] the drawing masks a value exactly when the shell does" "" "${_bad# }"
_f="$T/awst.json"; mkdir -p "$T/saved-awst"
zb_rec_new_v _id "$_f" review_lenses finding RLVALU "set $K=$_AWST here" > /dev/null
assert_eq "[EN2] a key id's plain tail is masked with it" "no" \
    "$([[ "$(zb_rec_render_people "$T/saved-awst" terminal "$_f" 2>/dev/null)" == *hunter22* ]] && echo yes || echo no)"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
