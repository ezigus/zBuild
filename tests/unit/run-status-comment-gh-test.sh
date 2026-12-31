#!/usr/bin/env bash
# Tests: the run-status comment's GitHub I/O (#2131, ADR-064, keeper e-1).
#
# One comment per run: POST once, PATCH forever after, id persisted
# atomically, rediscovered by the hidden marker when the id file is lost.
# Every failure is advisory — rc 0, one line in status-comment.log, nothing
# else. `gh` is a recording fake; no test here can reach GitHub.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "run-status-comment — GitHub I/O (#2131)"
setup_test_env "rsc-gh"

LIB="$REPO_ROOT/scripts/lib/run-status-comment.sh"
if ! source "$LIB" 2>/dev/null || ! declare -F rsc_upsert >/dev/null 2>&1; then
    assert_fail "[SPEC-0] rsc_upsert is defined" "missing"
    print_test_results; exit 1
fi
assert_pass "[SPEC-0] rsc_upsert is defined"

STATE="$TEST_TEMP_DIR/state"; mkdir -p "$STATE"
GH_LOG="$TEST_TEMP_DIR/gh.log"; GH_BODIES="$TEST_TEMP_DIR/bodies"; mkdir -p "$GH_BODIES"
GH_MODE="$TEST_TEMP_DIR/gh.mode"; printf 'ok' > "$GH_MODE"
GH_LIST="$TEST_TEMP_DIR/gh.list"; printf '[]' > "$GH_LIST"
export ZBUILD_STATUS_COMMENT_GH_TIMEOUT=600

# Recording fake: one line per call, the stdin body (when `body=@-`) saved,
# behaviour switched by a mode file so failure paths need no second stub.
cat > "$TEST_TEMP_DIR/bin/gh" <<MOCK
#!/usr/bin/env bash
args="\$*"
# Body first, log line second: a test that waits on the log must find the body already there.
case "\$args" in *body=@*) f="\${args##*body=@}"; f="\${f%% *}"; n="\$(ls "$GH_BODIES" | wc -l | tr -d ' ')"; cp "\$f" "$GH_BODIES/body-\$((n+1)).txt" ;; esac
printf '%s\n' "\$*" >> "$GH_LOG"
mode="\$(cat "$GH_MODE")"
case "\$args" in
  "auth status"*) exit 0 ;;
  *--paginate*) cat "$GH_LIST"; exit 0 ;;
  *"-X PATCH"*)
      case "\$mode" in
        fail404patch) echo "HTTP 404: Not Found" >&2; exit 1 ;;
        fail500) echo "HTTP 500: boom" >&2; exit 1 ;;
      esac
      echo '{}'; exit 0 ;;
  *issues/*/comments*)
      case "\$mode" in
        fail422) echo "HTTP 422: Validation Failed" >&2; exit 1 ;;
        fail500) echo "HTTP 500: boom" >&2; exit 1 ;;
      esac
      case "\$args" in *"--jq .id"*) echo 4242 ;; *) echo '{"id":4242}' ;; esac
      exit 0 ;;
esac
exit 1
MOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"

BODY="$TEST_TEMP_DIR/body.md"
printf '<!-- zbuild-run-status run_id=r-2131 -->\n### zbuild run `r-2131`\n**1 intake** · running\n' > "$BODY"

posts() { grep -c -E '^api repos/testuser/testrepo/issues/90000042/comments' "$GH_LOG" 2>/dev/null || true; }
patches() { grep -c -E '^api repos/testuser/testrepo/issues/comments/4242 .*-X PATCH' "$GH_LOG" 2>/dev/null || true; }

# ─── SPEC-1: first upsert creates; id persisted atomically ──────────────────
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"; rc=$?
assert_eq "[SPEC-1] rsc_upsert returns 0" "0" "$rc"
assert_eq "[SPEC-1] exactly one POST to the issue's comments" "1" "$(posts)"
assert_eq "[SPEC-1] no PATCH yet" "0" "$(patches)"
assert_file_exists "[SPEC-1] status-comment.json written" "$STATE/status-comment.json"
assert_eq "[SPEC-1] comment id persisted" "4242" "$(jq -r '.comment_id' "$STATE/status-comment.json")"
assert_eq "[SPEC-1] run id persisted" "r-2131" "$(jq -r '.run_id' "$STATE/status-comment.json")"
assert_eq "[SPEC-1] no temp file left beside the id" "0" "$(find "$STATE" -name 'status-comment.json.*' | wc -l | tr -d ' ')"
assert_contains "[SPEC-1] the body travelled as a file, verbatim" "$(cat "$GH_BODIES/body-1.txt")" 'run_id=r-2131'
assert_eq "[SPEC-1] rsc_id_load reads it back" "4242" "$(rsc_id_load "$STATE")"

# ─── SPEC-2: later upserts PATCH the same comment ───────────────────────────
printf '<!-- zbuild-run-status run_id=r-2131 -->\n### zbuild run `r-2131`\n**2 plan** · running\n' > "$BODY"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
assert_eq "[SPEC-2] POST count still 1" "1" "$(posts)"
assert_eq "[SPEC-2] two PATCHes to …/issues/comments/4242" "2" "$(patches)"
assert_contains "[SPEC-2] PATCH carries the new body" "$(cat "$GH_BODIES/body-3.txt")" '**2 plan**'

# ─── SPEC-3: lost id file → rediscover by marker, never a second POST ───────
rm -f "$STATE/status-comment.json"
printf '[{"id":11,"body":"unrelated"},{"id":4242,"body":"<!-- zbuild-run-status run_id=r-2131 -->\\nold"}]' > "$GH_LIST"
: > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
assert_eq "[SPEC-3] no POST after rediscovery" "0" "$(posts)"
assert_eq "[SPEC-3] one PATCH to the rediscovered id" "1" "$(patches)"
assert_eq "[SPEC-3] id file re-persisted" "4242" "$(rsc_id_load "$STATE")"
assert_eq "[SPEC-3] one paginated list call" "1" "$(grep -c -- '--paginate' "$GH_LOG")"

# A run id with jq-hostile characters still rediscovers (matched with --arg, never interpolated).
rm -f "$STATE/status-comment.json"
jq -n '[{id:4242, body:("<!-- zbuild-run-status run_id=" + "r\"q" + " -->")}]' > "$GH_LIST"
: > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 'r"q' "$BODY"
assert_eq "[SPEC-3] a quote in run_id does not break rediscovery (no POST)" "0" "$(posts)"
assert_eq "[SPEC-3] …the marked comment is PATCHed" "1" "$(patches)"

# A marker for a DIFFERENT run must not be adopted.
rm -f "$STATE/status-comment.json"
printf '[{"id":99,"body":"<!-- zbuild-run-status run_id=r-other -->"}]' > "$GH_LIST"
: > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
assert_eq "[SPEC-3] another run's marker is not adopted → POST" "1" "$(posts)"
assert_eq "[SPEC-3] …and no PATCH of the foreign comment" "0" "$(grep -c 'comments/99' "$GH_LOG")"

# ─── SPEC-4: failures are advisory ──────────────────────────────────────────
rm -f "$STATE/status-comment.json" "$STATE/status-comment.log"; printf '[]' > "$GH_LIST"
printf 'fail422' > "$GH_MODE"; : > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"; rc=$?
assert_eq "[SPEC-4] 422 on create → rc 0" "0" "$rc"
assert_file_not_exists "[SPEC-4] 422 on create → no id persisted" "$STATE/status-comment.json"
assert_contains "[SPEC-4] 422 logged" "$(cat "$STATE/status-comment.log")" '422'
assert_eq "[SPEC-4] the sidecar wrote no events.jsonl" "0" "$(find "$STATE" -name 'events.jsonl' | wc -l | tr -d ' ')"

printf 'ok' > "$GH_MODE"; : > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"     # create → 4242
printf 'fail500' > "$GH_MODE"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"; rc=$?
assert_eq "[SPEC-4] 500 on PATCH → rc 0" "0" "$rc"
assert_eq "[SPEC-4] 500 on PATCH keeps the id" "4242" "$(rsc_id_load "$STATE")"
assert_contains "[SPEC-4] 500 logged" "$(cat "$STATE/status-comment.log")" '500'

# ─── SPEC-5: PATCH 404 (comment deleted) → one re-create, then stop ────────
printf 'fail404patch' > "$GH_MODE"; : > "$GH_LOG"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
assert_eq "[SPEC-5] 404 on PATCH → one re-create" "1" "$(posts)"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY"
assert_eq "[SPEC-5] a second 404 never fans out into more POSTs" "1" "$(posts)"

# ─── SPEC-5b: the body field is `-F` (reads @file), never `-f` (literal) ───
# The fake above resolves `@file` for either flag; the real `gh api` does so
# only for --field. The first real run (#2137) posted its own temp path as the
# comment body — a defect no fake can show, so the flag is pinned as text.
assert_eq "[SPEC-5b] both gh writes use -F body=@file" "2" "$(grep -c -- '-F "body=@' "$LIB")"
assert_eq "[SPEC-5b] no gh write uses -f body=@file (a literal, not a file)" "0" "$(grep -c -- '-f "body=@' "$LIB")"

# ─── SPEC-7 (#2145): the post-run step finalizes a cancelled run's comment ──
# The runner's tail loop dies with the job at the 360-minute ceiling, so the
# comment stays "running" forever unless the post-run step finishes it.
print_test_section "7. rsc_finalize_issue finds the run's comment and finalizes it (#2145)"
printf 'ok' > "$GH_MODE"
: > "$GH_LOG"; rm -f "$GH_BODIES"/*
_fb="$(printf '%s\n### zbuild run `r-cancel` · issue #90000042 · **running**\nengine `abc1234` (`main`) · started 9:16 PM ET\ncurrent: **9.2.2 spec-correspondence**\n**1:07 AM ET → running** · **9.2.2 spec-correspondence** · iter 2\n' "${_RSC_MARKER_PREFIX}r-cancel -->")"
jq -n --arg b "$_fb" '[{"id": 7777, "user": {"login": "github-actions[bot]"}, "body": "unrelated"}, {"id": 8888, "user": {"login": "github-actions[bot]"}, "body": $b}]' > "$GH_LIST"
if declare -F rsc_finalize_issue >/dev/null 2>&1; then
    # #2166: the ceiling wording needs the run's start time (6h before "now").
    rc=0; ZBUILD_STATUS_NOW=2026-09-19T07:17:00Z rsc_finalize_issue "$STATE" "testuser/testrepo" 90000042 cancelled 2026-09-19T01:16:58Z || rc=$?
    assert_eq "[SPEC-7] finalize returns 0" "0" "$rc"
    assert_contains "[SPEC-7] the run's comment (8888) is PATCHed, not 7777" "$(grep -c 'comments/8888 -X PATCH' "$GH_LOG")" "1"
    _last="$(ls "$GH_BODIES" | sort | tail -1)"
    assert_contains "[SPEC-7] the PATCHed body says cancelled at the ceiling" "$(cat "$GH_BODIES/$_last" 2>/dev/null)" "cancelled at the 360-minute ceiling"
    assert_contains "[SPEC-7] …and how to resume" "$(cat "$GH_BODIES/$_last" 2>/dev/null)" "re-add \`zbuild-run\` to resume"
    assert_eq "[SPEC-7] no POST (never a second comment)" "0" "$(grep -c 'issues/90000042/comments -F' "$GH_LOG" || true)"
    # review on #2146: `gh api --paginate` emits one JSON array PER PAGE. When
    # run-status comments sit on two pages, a per-document `last | .id` yields
    # "7777\n8888", the id check fails and finalize silently gives up.
    : > "$GH_LOG"; rm -f "$GH_BODIES"/*
    _fb_old="$(printf '%s\n### zbuild run `r-old` · issue #90000042 · **success**\n' "${_RSC_MARKER_PREFIX}r-old -->")"
    { jq -n --arg b "$_fb_old" '[{"id": 7777, "body": $b}, {"id": 7778, "body": "unrelated"}]'
      jq -n --arg b "$_fb" '[{"id": 8887, "body": "unrelated"}, {"id": 8888, "body": $b}]'; } > "$GH_LIST"
    # #2166: the ceiling wording needs the run's start time (6h before "now").
    rc=0; ZBUILD_STATUS_NOW=2026-09-19T07:17:00Z rsc_finalize_issue "$STATE" "testuser/testrepo" 90000042 cancelled 2026-09-19T01:16:58Z || rc=$?
    assert_eq "[SPEC-7b] markers on two pages: the LAST one (8888) is PATCHed" "1" "$(grep -c 'comments/8888 -X PATCH' "$GH_LOG" || true)"
    assert_eq "[SPEC-7b] …and the older run's comment (7777) is left alone" "0" "$(grep -c 'comments/7777 -X PATCH' "$GH_LOG" || true)"
else
    assert_fail "[SPEC-7] rsc_finalize_issue exists" "function not defined"
fi


# ─── SPEC-6: gh call is bounded by the watchdog ─────────────────────────────
# The watchdog is the engine's timer, named `gh`: a hung gh is fired, never
# waited out (ADR-012 §3).
cat > "$TEST_TEMP_DIR/bin/gh" <<MOCK
#!/usr/bin/env bash
printf 'x\n' >> "$TEST_TEMP_DIR/gh-started"
exec sleep 600
MOCK
chmod +x "$TEST_TEMP_DIR/bin/gh"
rm -f "$STATE/status-comment.json"
_RSC_GIVEN_UP=0; _RSC_RECREATED=0     # SPEC-5 gave up for that "run"; fresh process semantics here
export ZBUILD_STATUS_COMMENT_GH_TIMEOUT=600
_s6() { local rc=0; rsc_upsert "$STATE" "testuser/testrepo" 90000042 "r-2131" "$BODY" || rc=$?; printf '%s' "$rc" > "$TEST_TEMP_DIR/s6.rc"; }
# Two calls hang in turn (the comment list, then the create): each is fired.
_frc=0; zb_test_run_firing "$TEST_TEMP_DIR/gh-started" gh,gh _s6 || _frc=$?
assert_eq "[SPEC-6] hung gh → rc 0" "0" "$(cat "$TEST_TEMP_DIR/s6.rc" 2>/dev/null)"
assert_eq "[SPEC-6] hung gh is killed by the watchdog (the fired limit ends it, not the test's bound)" "0" "$_frc"
assert_contains "[SPEC-6] timeout logged" "$(cat "$STATE/status-comment.log")" "timeout after 600s"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
