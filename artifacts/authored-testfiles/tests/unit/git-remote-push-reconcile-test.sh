#!/usr/bin/env bash
# Unit test: scripts/lib/git-remote.sh zbuild_push_reconcile (Issue PR).
#
# Reconciles origin/<branch> with local HEAD before pushing so the pr-open /
# merge stages tolerate an already-pushed / diverged remote branch instead of
# hard-failing on `git push -u` (the #952 dogfood failure). A mock `git` on PATH
# records its args to a log and returns test-driven output/exit codes.
#
# SPEC coverage (design zbuild/design-issue-pr-push, red-first):
#   [T1] branch absent            → `git push -u origin B`, rc 0
#   [T2] up-to-date               → NO push, rc 0
#   [T3] fast-forward             → `git push origin B` (no --force*), rc 0
#   [T4] diverged (feature)       → `git push --force-with-lease=B:<sha> origin B`, rc 0
#   [T5] genuine push failure     → rc 3, stderr surfaced in ZBUILD_PUSH_RECONCILE_ERR
#   [T6] never force default      → rc 4, no --force*, err mentions default branch
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "git-remote.sh: zbuild_push_reconcile (Issue PR)"
setup_test_env "git-remote-push-reconcile"

# ─── Mock git ────────────────────────────────────────────────────────────────
# Behaviour is driven by MOCK_* env vars; every invocation is logged to
# GIT_MOCK_LOG so the assertions can inspect exactly which push (if any) ran.
export GIT_MOCK_LOG="$TEST_TEMP_DIR/git.log"
_mockbin="$TEST_TEMP_DIR/bin"; mkdir -p "$_mockbin"
cat > "$_mockbin/git" <<'GITMOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GIT_MOCK_LOG"
# Real git accepts `-C <dir>` BEFORE the subcommand, and the shared default-branch
# resolver (#1655) anchors every call that way. Without this strip the subcommand
# dispatch below saw "-C", fell to the `*)` catch-all, and symbolic-ref silently
# returned nothing — which made zbuild_default_branch resolve "main" for a repo
# whose origin/HEAD says develop, i.e. exactly the case T6b exists to pin.
if [[ "${1:-}" == "-C" ]]; then shift 2; fi
case "${1:-}" in
    ls-remote)    printf '%s\n' "${MOCK_LS_REMOTE:-}"; exit "${MOCK_LS_REMOTE_RC:-0}" ;;
    rev-parse)    [[ "${2:-}" == "HEAD" ]] && printf '%s\n' "${MOCK_HEAD_SHA:-localsha}"; exit 0 ;;
    fetch)        exit 0 ;;
    cat-file)     exit "${MOCK_CATFILE_RC:-0}" ;;
    merge-base)
        # `merge-base --is-ancestor A B` — args: $2=--is-ancestor $3=A $4=B.
        # ff check is `<remote_sha> HEAD` ($4==HEAD); the strictly-behind check
        # is `HEAD <remote_sha>` ($3==HEAD). Answer each independently.
        if [[ "${3:-}" == "HEAD" ]]; then exit "${MOCK_HEAD_ANCESTOR_RC:-1}"
        else exit "${MOCK_ANCESTOR_RC:-0}"; fi ;;
    push)         [[ -n "${MOCK_PUSH_STDERR:-}" ]] && printf '%s\n' "$MOCK_PUSH_STDERR" >&2; exit "${MOCK_PUSH_RC:-0}" ;;
    branch)       exit 0 ;;
    symbolic-ref) printf '%s\n' "${MOCK_ORIGIN_HEAD:-origin/main}"; exit "${MOCK_SYMREF_RC:-0}" ;;
    config)       printf '%s\n' "${MOCK_CONFIG_DEFAULT:-main}"; exit 0 ;;
    *)            exit 0 ;;
esac
GITMOCK
chmod +x "$_mockbin/git"
export PATH="$_mockbin:$PATH"
# Mark all knobs for export so the mock git subprocess sees per-case values.
export MOCK_LS_REMOTE MOCK_LS_REMOTE_RC MOCK_HEAD_SHA MOCK_CATFILE_RC \
       MOCK_ANCESTOR_RC MOCK_HEAD_ANCESTOR_RC MOCK_PUSH_RC MOCK_PUSH_STDERR \
       MOCK_ORIGIN_HEAD MOCK_SYMREF_RC MOCK_CONFIG_DEFAULT

# shellcheck source=../../scripts/lib/git-remote.sh
source "$REPO_ROOT/scripts/lib/git-remote.sh"

# Reset per-case mock state + log. Clear (not unset) to preserve export flags.
_reset() {
    : > "$GIT_MOCK_LOG"
    MOCK_LS_REMOTE="" MOCK_LS_REMOTE_RC="" MOCK_HEAD_SHA="" MOCK_CATFILE_RC="" \
        MOCK_ANCESTOR_RC="" MOCK_HEAD_ANCESTOR_RC="" MOCK_PUSH_RC="" MOCK_PUSH_STDERR="" \
        MOCK_ORIGIN_HEAD="" MOCK_SYMREF_RC="" MOCK_CONFIG_DEFAULT=""
    ZBUILD_PUSH_RECONCILE_ERR=""
}

# ─── T1: branch absent → push -u ─────────────────────────────────────────────
print_test_section "T1: absent remote branch → push -u"
_reset
MOCK_LS_REMOTE=""            # ls-remote empty ⇒ branch absent
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T1] rc == 0" "0" "$_rc"
assert_contains "[T1] recorded 'push -u origin featB'" "$(cat "$GIT_MOCK_LOG")" "push -u origin featB"

# ─── T2: up-to-date → no push ────────────────────────────────────────────────
print_test_section "T2: remote == local → skip push"
_reset
MOCK_LS_REMOTE="deadbeef refs/heads/featB"
MOCK_HEAD_SHA="deadbeef"
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T2] rc == 0" "0" "$_rc"
if grep -q '^push' "$GIT_MOCK_LOG"; then
    assert_fail "[T2] no push recorded" "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T2] no push recorded"
fi

# ─── T3: fast-forward → plain push (no force) ────────────────────────────────
print_test_section "T3: remote is ancestor → fast-forward push"
_reset
MOCK_LS_REMOTE="oldsha refs/heads/featB"
MOCK_HEAD_SHA="newsha"
MOCK_ANCESTOR_RC=0           # oldsha is ancestor of HEAD
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T3] rc == 0" "0" "$_rc"
assert_contains "[T3] recorded 'push origin featB'" "$(cat "$GIT_MOCK_LOG")" "push origin featB"
if grep -q -- '--force' "$GIT_MOCK_LOG"; then
    assert_fail "[T3] no --force on fast-forward" "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T3] no --force on fast-forward"
fi

# ─── T4: diverged feature branch → --force-with-lease ────────────────────────
print_test_section "T4: diverged → --force-with-lease on feature branch"
_reset
MOCK_LS_REMOTE="divsha refs/heads/featB"
MOCK_HEAD_SHA="newsha"
MOCK_ANCESTOR_RC=1           # remote NOT ancestor ⇒ diverged
MOCK_ORIGIN_HEAD="origin/main"
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T4] rc == 0" "0" "$_rc"
assert_contains "[T4] recorded force-with-lease with expected remote sha" \
    "$(cat "$GIT_MOCK_LOG")" "push --force-with-lease=featB:divsha origin featB"

# ─── T4b: remote STRICTLY AHEAD → no-op skip (never rewind origin) ───────────
# HEAD is an ancestor of the remote tip (remote has extra commits we don't).
# This is NOT divergence: a force-with-lease here would rewind origin and delete
# the remote-only commits (the lease is pinned to the tip we read, so it would
# NOT refuse). Must be a no-op skip.
print_test_section "T4b: remote strictly ahead → skip, never force"
_reset
MOCK_LS_REMOTE="aheadsha refs/heads/featB"
MOCK_HEAD_SHA="oldsha"
MOCK_ANCESTOR_RC=1           # remote tip is NOT an ancestor of HEAD (ff fails)
MOCK_HEAD_ANCESTOR_RC=0      # HEAD IS an ancestor of remote tip ⇒ strictly behind
MOCK_ORIGIN_HEAD="origin/main"
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T4b] rc == 0 (no-op skip when remote is ahead)" "0" "$_rc"
if grep -qE '^push' "$GIT_MOCK_LOG"; then
    assert_fail "[T4b] no push when remote strictly ahead (preserves remote commits)" \
        "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T4b] no push when remote strictly ahead (preserves remote commits)"
fi
if grep -q -- '--force' "$GIT_MOCK_LOG"; then
    assert_fail "[T4b] no force-with-lease when remote strictly ahead" \
        "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T4b] no force-with-lease when remote strictly ahead"
fi

# ─── T5: genuine push failure → rc 3, stderr surfaced ────────────────────────
print_test_section "T5: push fails → rc 3 with real stderr"
_reset
MOCK_LS_REMOTE=""            # absent ⇒ push -u path
MOCK_PUSH_RC=1
MOCK_PUSH_STDERR="! [rejected] featB -> featB (fetch first)"
zbuild_push_reconcile "featB"; _rc=$?
assert_eq "[T5] rc == 3 on genuine failure" "3" "$_rc"
assert_contains "[T5] stderr surfaced in ZBUILD_PUSH_RECONCILE_ERR" \
    "$ZBUILD_PUSH_RECONCILE_ERR" "rejected"

# ─── T6: never force-push the default branch ─────────────────────────────────
print_test_section "T6: refuse to force-push default branch"
_reset
MOCK_LS_REMOTE="divsha refs/heads/main"
MOCK_HEAD_SHA="newsha"
MOCK_ANCESTOR_RC=1           # diverged
MOCK_ORIGIN_HEAD="origin/main"
zbuild_push_reconcile "main"; _rc=$?
assert_eq "[T6] rc == 4 (refused)" "4" "$_rc"
if grep -q -- '--force' "$GIT_MOCK_LOG"; then
    assert_fail "[T6] no force-push on default branch" "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T6] no force-push on default branch"
fi
assert_contains "[T6] err mentions default branch" \
    "$ZBUILD_PUSH_RECONCILE_ERR" "default branch"

# ─── T6b: default resolved via origin/HEAD (not literally 'main') ────────────
print_test_section "T6b: refuse when branch == resolved origin/HEAD default"
_reset
MOCK_LS_REMOTE="divsha refs/heads/develop"
MOCK_HEAD_SHA="newsha"
MOCK_ANCESTOR_RC=1
MOCK_ORIGIN_HEAD="origin/develop"   # repo default is develop
zbuild_push_reconcile "develop"; _rc=$?
assert_eq "[T6b] rc == 4 (refused via resolved default)" "4" "$_rc"
if grep -q -- '--force' "$GIT_MOCK_LOG"; then
    assert_fail "[T6b] no force-push on resolved default branch" "$(grep '^push' "$GIT_MOCK_LOG")"
else
    assert_pass "[T6b] no force-push on resolved default branch"
fi

# ─── Real git: decoy refs whose name ends in refs/heads/<branch> ─────────────
# `git ls-remote origin <branch>` matches by the END of a ref name, so decoys
# like refs/heads/a/refs/heads/<branch> also match (ADR-057 amendment 2026-11-29).
# These cases use a real bare origin; a logging wrapper (delegating to real git)
# records every invocation so "runs no push" is observable.
_cleanpath=":${PATH//:/::}:"; _cleanpath="${_cleanpath//:$_mockbin:/}"; _cleanpath="${_cleanpath//::/:}"; _cleanpath="${_cleanpath#:}"; _cleanpath="${_cleanpath%:}"
_realgit="$(PATH="$_cleanpath" command -v git)"
_wrapbin="$TEST_TEMP_DIR/wrapbin"; mkdir -p "$_wrapbin"
export REAL_GIT="$_realgit" REAL_GIT_LOG="$TEST_TEMP_DIR/real-git.log"
cat > "$_wrapbin/git" <<'WRAP'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$REAL_GIT_LOG"
exec "$REAL_GIT" "$@"
WRAP
chmod +x "$_wrapbin/git"

# _real_setup <name> — fresh bare origin + clone on branch "feat" with commits
# base → mid → tip (HEAD), plus an unrelated-history side commit. Sets _O _L and
# _BASE _MID _TIP _SIDE. Runs with real git (setup is not under test).
_real_setup() {
    local d="$TEST_TEMP_DIR/real-$1"
    _O="$d/origin.git"; _L="$d/local"
    mkdir -p "$d"
    "$_realgit" init -q --bare "$_O"
    "$_realgit" init -q -b feat "$_L"
    "$_realgit" -C "$_L" config user.email t@t
    "$_realgit" -C "$_L" config user.name t
    "$_realgit" -C "$_L" commit -q --allow-empty -m base
    _BASE="$("$_realgit" -C "$_L" rev-parse HEAD)"
    "$_realgit" -C "$_L" commit -q --allow-empty -m mid
    _MID="$("$_realgit" -C "$_L" rev-parse HEAD)"
    "$_realgit" -C "$_L" commit -q --allow-empty -m tip
    _TIP="$("$_realgit" -C "$_L" rev-parse HEAD)"
    "$_realgit" -C "$_L" checkout -q -b side "$_BASE"
    "$_realgit" -C "$_L" commit -q --allow-empty -m side
    _SIDE="$("$_realgit" -C "$_L" rev-parse HEAD)"
    "$_realgit" -C "$_L" checkout -q feat
    "$_realgit" -C "$_L" remote add origin "$_O"
    "$_realgit" -C "$_L" push -q origin "$_BASE:refs/heads/seed-base" "$_MID:refs/heads/seed-mid" \
        "$_SIDE:refs/heads/seed-side" "$_TIP:refs/heads/seed-tip"
    : > "$REAL_GIT_LOG"
}

# _real_reconcile — run zbuild_push_reconcile feat in the clone with the logging
# wrapper first on PATH; sets _rc and restores PATH.
_real_reconcile() {
    local _savepath="$PATH"
    PATH="$_wrapbin:$_cleanpath"
    ( cd "$_L" && zbuild_push_reconcile "feat" ); _rc=$?
    PATH="$_savepath"
}

# ─── DSREAD-1: exact ref wins over decoys before and after it ────────────────
print_test_section "DSREAD-1: decoys sorting before and after the branch ref"
# Given
_real_setup read
"$_realgit" -C "$_L" push -q "$_O" "$_TIP:refs/heads/feat" \
    "$_MID:refs/heads/a/refs/heads/feat" "$_SIDE:refs/heads/z/refs/heads/feat"
# When
_real_reconcile
# Then
assert_eq "[#2662/DSREAD-1] rc == 0" "0" "$_rc"
_pushes="$(grep -E '^push' "$REAL_GIT_LOG" || true)"
assert_eq "[#2662/DSREAD-1] no push run" "" "$_pushes"
assert_eq "[#2662/DSREAD-1] origin's own ref untouched" "$_TIP" \
    "$("$_realgit" -C "$_O" rev-parse refs/heads/feat)"

# ─── DSABSN-1: only a decoy exists → branch absent, first push ───────────────
print_test_section "DSABSN-1: decoy only, no own ref"
# Given
_real_setup absent
"$_realgit" -C "$_L" push -q "$_O" "$_TIP:refs/heads/a/refs/heads/feat"
# When
_real_reconcile
# Then
assert_eq "[#2662/DSABSN-1] rc == 0" "0" "$_rc"
assert_contains "[#2662/DSABSN-1] pushed as first push (push -u)" \
    "$(cat "$REAL_GIT_LOG")" "push -u origin feat"
assert_eq "[#2662/DSABSN-1] origin's own ref now at HEAD" "$_TIP" \
    "$("$_realgit" -C "$_O" rev-parse --verify -q refs/heads/feat || true)"

# ─── DSPUSH-1: decoy at HEAD, own ref behind → own ref advanced ──────────────
print_test_section "DSPUSH-1: decoy at local HEAD, own ref behind"
# Given
_real_setup push
"$_realgit" -C "$_L" push -q "$_O" "$_MID:refs/heads/feat" \
    "$_TIP:refs/heads/a/refs/heads/feat"
# When
_real_reconcile
# Then
assert_eq "[#2662/DSPUSH-1] origin's own ref advanced to local HEAD" "$_TIP" \
    "$("$_realgit" -C "$_O" rev-parse refs/heads/feat)"
assert_eq "[#2662/DSPUSH-1] rc == 0" "0" "$_rc"

# Cleanup — only TEST_TEMP_DIR and exported REAL_GIT* vars were touched
unset REAL_GIT REAL_GIT_LOG

cleanup_test_env
print_test_results
exit $((FAIL > 0))
