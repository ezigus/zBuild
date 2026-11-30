#!/usr/bin/env bash
# Tests: scripts/release.sh _release_prepend_changelog serialises on a git-dir
# lock (#1608, ADR-041 amendment). Split from release-sh-test.sh (500-line rule).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "release.sh — CHANGELOG prepend lock (#1608)"
setup_test_env "release-sh-changelog-lock"

# ─── DSCLG: _release_prepend_changelog serialises on a git-dir lock (#1608) ───
# release.sh runs main() on source, so extract just the function under test.
_dsclg_fn="$TEST_TEMP_DIR/dsclg-fn.sh"
awk '/^_release_prepend_changelog\(\) \{/{f=1} f{print} f && /^}/{exit}' \
    "$REPO_ROOT/scripts/release.sh" > "$_dsclg_fn"
[[ -s "$_dsclg_fn" ]] || assert_fail "DSCLG setup: _release_prepend_changelog extracted from release.sh"

# _dsclg_call <repo> <version> [shell prefix]: run the function from inside repo.
_dsclg_call() {
    local repo="$1" ver="$2" pre="${3:-}"
    ( cd "$repo" && bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$2"
        '"$pre"'
        _release_prepend_changelog "$3/CHANGELOG.md" "## [$4]
- entry $4" "$4"' _ "$REPO_ROOT" "$_dsclg_fn" "$repo" "$ver" )
}

_dsclg_repo() {
    local r="$1"
    mkdir -p "$r"
    git -C "$r" init -q
    git -C "$r" config user.email t@example.com
    git -C "$r" config user.name t
    printf '# Changelog\n\nKeep a Changelog header.\n\n## [1.0.0]\n- first\n' > "$r/CHANGELOG.md"
    git -C "$r" add CHANGELOG.md
    git -C "$r" commit -q -m init
}

_dsclg_count() { grep -cE "^## \[$2\]" "$1/CHANGELOG.md" || true; }

# Two calls released together by a busy barrier (no sleep).
_dsclg_pair() {
    local repo="$1" v1="$2" v2="$3" go="$TEST_TEMP_DIR/dsclg-go-$$"
    rm -f "$go"
    ( until [[ -e "$go" ]]; do :; done; _dsclg_call "$repo" "$v1" ) >/dev/null 2>&1 &
    local p1=$!
    ( until [[ -e "$go" ]]; do :; done; _dsclg_call "$repo" "$v2" ) >/dev/null 2>&1 &
    local p2=$!
    : > "$go"
    wait "$p1" || true
    wait "$p2" || true
    rm -f "$go"
}

# Deterministic overlap: each call, just before its final mv, announces itself and
# spins (bounded by count, not clock) until the other has announced too. Without a
# lock both have read the file by then, so the later mv drops the earlier section
# every time. With the lock the second call cannot reach mv until the first is done,
# so the spin simply runs out and the call goes on.
_dsclg_overlap_pair() {
    local repo="$1" v1="$2" v2="$3" d="$TEST_TEMP_DIR/dsclg-ov-$$"
    rm -rf "$d"; mkdir -p "$d"
    local hook='mv() {
        : > "$DSCLG_D/at-$DSCLG_ME"
        local n=0
        until [[ -e "$DSCLG_D/at-$DSCLG_OTHER" ]] || (( ++n > 3000000 )); do :; done
        command mv "$@"
    }'
    ( export DSCLG_D="$d" DSCLG_ME=a DSCLG_OTHER=b; _dsclg_call "$repo" "$v1" "$hook" ) >/dev/null 2>&1 &
    local p1=$!
    ( export DSCLG_D="$d" DSCLG_ME=b DSCLG_OTHER=a; _dsclg_call "$repo" "$v2" "$hook" ) >/dev/null 2>&1 &
    local p2=$!
    wait "$p1" || true
    wait "$p2" || true
    _dsclg_mv_calls="$(find "$d" -name 'at-*' | wc -l)"
    rm -rf "$d"
}

# Given — a CHANGELOG with header and [1.0.0]; both calls forced to overlap
_r="$TEST_TEMP_DIR/dsclg-diff"; _dsclg_repo "$_r"
_cl="$_r/CHANGELOG.md"
# When — two different-version calls run concurrently
_dsclg_overlap_pair "$_r" 1.0.1.1 1.0.1.2
# Then — both new sections sit above [1.0.0], header intact, no duplicates
_la="$(grep -nE '^## \[1\.0\.1\.1\]' "$_cl" | cut -d: -f1 || true)"
_lb="$(grep -nE '^## \[1\.0\.1\.2\]' "$_cl" | cut -d: -f1 || true)"
_lo="$(grep -nE '^## \[1\.0\.0\]' "$_cl" | cut -d: -f1 || true)"
if [[ "$_la" =~ ^[0-9]+$ && "$_lb" =~ ^[0-9]+$ && "$_lo" =~ ^[0-9]+$ ]] \
   && (( _la < _lo && _lb < _lo )) \
   && [[ "$(_dsclg_count "$_r" '1\.0\.1\.1')" == "1" && "$(_dsclg_count "$_r" '1\.0\.1\.2')" == "1" ]] \
   && [[ "$(sed -n 1p "$_cl")" == "# Changelog" ]] \
   && grep -q 'Keep a Changelog header' "$_cl"; then
    assert_pass "[DSCLG-2] concurrent different-version prepends keep both sections above [1.0.0], header intact"
else
    assert_fail "[DSCLG-2] different-version overlap lost or misplaced a section: $(tr '\n' '|' < "$_cl")"
fi

# Given — a CHANGELOG with header and [1.0.0]; both calls forced to overlap
_r="$TEST_TEMP_DIR/dsclg-same"; _dsclg_repo "$_r"
# When — two same-version calls run concurrently
_dsclg_overlap_pair "$_r" 1.0.1.5 1.0.1.5
# Then — exactly one section for that version, and [1.0.0] is still present
if [[ "$(_dsclg_count "$_r" '1\.0\.1\.5')" == "1" ]] \
   && [[ "$(_dsclg_count "$_r" '1\.0\.0')" == "1" ]]; then
    assert_pass "[DSCLG-1] concurrent same-version prepends leave exactly one section and keep [1.0.0]"
else
    assert_fail "[DSCLG-1] same-version overlap duplicated or lost a section: $(tr '\n' '|' < "$_r/CHANGELOG.md")"
fi
# Serialised: the second call's check sees the first's section and never writes.
# Unserialised, both pass the check and both reach the write.
if [[ "$_dsclg_mv_calls" == "1" ]]; then
    assert_pass "[DSCLG-1] only one of two same-version calls wrote (the other saw the section under the lock)"
else
    assert_fail "[DSCLG-1] ${_dsclg_mv_calls} same-version calls reached the write; the check is not serialised with it"
fi

# Given — another process holds the lock and, while holding it, writes V's section
_in="$TEST_TEMP_DIR/dsclg-inside"; _dsclg_repo "$_in"
_in_file="$(git -C "$_in" rev-parse --absolute-git-dir)/zbuild-changelog.lock"
_in_marker="$TEST_TEMP_DIR/dsclg-in-held"; _in_fifo="$TEST_TEMP_DIR/dsclg-in-fifo"
mkfifo "$_in_fifo"
flock "$_in_file" bash -c '
    touch "$1"; read -r _ < "$2"
    printf "# Changelog\n\nKeep a Changelog header.\n\n## [1.0.1.6]\n- by holder\n\n## [1.0.0]\n- first\n" > "$3"' \
    _ "$_in_marker" "$_in_fifo" "$_in/CHANGELOG.md" &
_in_pid=$!
_n=0
until [[ -e "$_in_marker" ]] || (( ++_n > 2000000 )); do :; done
# When — the function is called for V, then the holder writes and releases
(
    cd "$_in" && bash -c '
        source "$1/scripts/lib/helpers.sh"; source "$2"
        rc=0
        _release_prepend_changelog "$3/CHANGELOG.md" "## [1.0.1.6]
- by caller" "1.0.1.6" || rc=$?
        echo "RC=$rc SKIPPED=${_RELEASE_CHANGELOG_SKIPPED:-unset}"' \
        _ "$REPO_ROOT" "$_dsclg_fn" "$_in"
) > "$TEST_TEMP_DIR/dsclg-in-out" 2>&1 &
_in_caller=$!
# release the holder once the caller is blocked in flock (or has already finished)
_n=0
while kill -0 "$_in_caller" 2>/dev/null && (( ++_n < 300000 )); do
    _desc=" $_in_caller"
    for _i in 1 2 3 4; do
        _desc+=" $(ps -e -o pid=,ppid= | awk -v s="$_desc " '{ if (index(s, " "$2" ")) printf "%s ", $1 }')"
    done
    _blocked="$(ps -e -o pid=,stat=,args= | awk -v s="$_desc " 'index(s, " "$1" ") && $2 ~ /^S/ && $0 ~ /flock/' || true)"
    [[ -n "$_blocked" ]] && break
done
echo go > "$_in_fifo"
wait "$_in_pid" || true
wait "$_in_caller" || true
_in_out="$(cat "$TEST_TEMP_DIR/dsclg-in-out")"
# Then — exits zero and reports skipped; exactly one section for V
assert_contains "[DSCLG-10] check inside the lock: exit zero and section reported skipped" \
    "$_in_out" "RC=0 SKIPPED=1"
if [[ "$(_dsclg_count "$_in" '1\.0\.1\.6')" == "1" ]]; then
    assert_pass "[DSCLG-10] CHANGELOG holds exactly one section for V"
else
    assert_fail "[DSCLG-10] expected one [1.0.1.6] section, got $(_dsclg_count "$_in" '1\.0\.1\.6')"
fi

# Given — another process holds the lock file in the git dir; wait is 0
_lk="$TEST_TEMP_DIR/dsclg-lock"; _dsclg_repo "$_lk"
_lk_file="$(git -C "$_lk" rev-parse --absolute-git-dir)/zbuild-changelog.lock"
_lk_marker="$TEST_TEMP_DIR/dsclg-held"; _lk_fifo="$TEST_TEMP_DIR/dsclg-fifo"
mkfifo "$_lk_fifo"
flock "$_lk_file" bash -c 'touch "$1"; read -r _ < "$2"' _ "$_lk_marker" "$_lk_fifo" &
_lk_pid=$!
_n=0
until [[ -e "$_lk_marker" ]] || (( ++_n > 2000000 )); do :; done
_lk_before="$TEST_TEMP_DIR/dsclg-before.md"
cp "$_lk/CHANGELOG.md" "$_lk_before"
# When — the function is called
_lk_rc=0
_lk_out="$(_dsclg_call "$_lk" 1.0.1.9 'export ZBUILD_CHANGELOG_LOCK_WAIT=0' 2>&1)" || _lk_rc=$?
# Then — non-zero exit, output names the lock, CHANGELOG byte-for-byte unchanged
if [[ -e "$_lk_marker" && "$_lk_rc" -ne 0 ]]; then
    assert_pass "[DSCLG-3] lock timeout exits non-zero"
else
    assert_fail "[DSCLG-3] lock timeout must exit non-zero (rc=${_lk_rc})"
fi
assert_contains "[DSCLG-3] lock timeout output names the lock file" "$_lk_out" "zbuild-changelog.lock"
if [[ -e "$_lk_marker" ]] \
   && cmp -s "$_lk/CHANGELOG.md" "$_lk_before"; then
    assert_pass "[DSCLG-4] lock timeout leaves the CHANGELOG unchanged"
else
    assert_fail "[DSCLG-4] CHANGELOG changed despite lock timeout"
fi
# Cleanup — release the holder
echo go > "$_lk_fifo"
wait "$_lk_pid" || true

# Given — a temp git repo with a committed CHANGELOG
_ok="$TEST_TEMP_DIR/dsclg-ok"; _dsclg_repo "$_ok"
# When — the function succeeds
_ok_rc=0
_dsclg_call "$_ok" 1.0.1.3 >/dev/null 2>&1 || _ok_rc=$?
# Then — only the CHANGELOG is dirty, and the lock lives in the git dir
_ok_status="$(git -C "$_ok" status --porcelain)"
if [[ "$_ok_rc" -eq 0 && "$_ok_status" == " M CHANGELOG.md" ]]; then
    assert_pass "[DSCLG-7] successful call leaves only CHANGELOG.md modified"
else
    assert_fail "[DSCLG-7] expected only ' M CHANGELOG.md' (rc=${_ok_rc}) got: ${_ok_status}"
fi
assert_file_exists "[DSCLG-7] lock file exists in the git dir" \
    "$(git -C "$_ok" rev-parse --absolute-git-dir)/zbuild-changelog.lock"

# Given — zbuild_has_flock reports false, and another process holds the lock
_nf="$TEST_TEMP_DIR/dsclg-noflock"; _dsclg_repo "$_nf"
_nf_file="$(git -C "$_nf" rev-parse --absolute-git-dir)/zbuild-changelog.lock"
_nf_marker="$TEST_TEMP_DIR/dsclg-nf-held"; _nf_fifo="$TEST_TEMP_DIR/dsclg-nf-fifo"
mkfifo "$_nf_fifo"
flock "$_nf_file" bash -c 'touch "$1"; read -r _ < "$2"' _ "$_nf_marker" "$_nf_fifo" &
_nf_pid=$!
_n=0
until [[ -e "$_nf_marker" ]] || (( ++_n > 2000000 )); do :; done
# When — the function is called with a zero lock wait
_nf_rc=0
_dsclg_call "$_nf" 1.0.1.4 'zbuild_has_flock() { return 1; }; export ZBUILD_CHANGELOG_LOCK_WAIT=0' >/dev/null 2>&1 || _nf_rc=$?
# Then — the section is written and the call exits zero despite the held lock
if [[ "$_nf_rc" -eq 0 && "$(_dsclg_count "$_nf" '1\.0\.1\.4')" == "1" ]]; then
    assert_pass "[DSCLG-8] without flock the section is still written (unlocked), exit 0"
else
    assert_fail "[DSCLG-8] no-flock write failed (rc=${_nf_rc})"
fi
# Cleanup — release the holder
echo go > "$_nf_fifo"
wait "$_nf_pid" || true

# Given — a checkout in which git rev-parse fails with an error that is not "not a git repository"
_gf="$TEST_TEMP_DIR/dsclg-gitfail"; _dsclg_repo "$_gf"
_gf_real="$(command -v git)"
_gf_shim="$TEST_TEMP_DIR/dsclg-git-shim"; mkdir -p "$_gf_shim"
cat > "$_gf_shim/git" <<SHIM
#!/usr/bin/env bash
for _a in "\$@"; do
    if [[ "\$_a" == rev-parse ]]; then
        echo "fatal: unable to access '.git/config': Permission denied" >&2
        exit 128
    fi
done
exec "$_gf_real" "\$@"
SHIM
chmod +x "$_gf_shim/git"
# When — the function is called
_gf_before="$TEST_TEMP_DIR/dsclg-gf-before"
cp "$_gf/CHANGELOG.md" "$_gf_before"
_gf_rc=0
_dsclg_call "$_gf" 1.0.1.14 "export PATH='$_gf_shim':\"\$PATH\"" >"$TEST_TEMP_DIR/dsclg-gf-out" 2>&1 || _gf_rc=$?
_gf_out="$(cat "$TEST_TEMP_DIR/dsclg-gf-out")"
# Then — it exits non-zero, names the lock, and leaves the CHANGELOG unchanged
if [[ "$_gf_rc" -ne 0 ]]; then
    assert_pass "[DSCLG-14] git dir undeterminable in a real checkout: exits non-zero"
else
    assert_fail "[DSCLG-14] must fail closed when git rev-parse fails, got rc=0"
fi
if [[ "$_gf_out" == *lock* ]]; then
    assert_pass "[DSCLG-14] output names the lock"
else
    assert_fail "[DSCLG-14] output must name the lock, got: ${_gf_out}"
fi
if cmp -s "$_gf_before" "$_gf/CHANGELOG.md"; then
    assert_pass "[DSCLG-14] CHANGELOG is byte-for-byte unchanged"
else
    assert_fail "[DSCLG-14] CHANGELOG changed despite fail-closed"
fi

# Given — a CHANGELOG in a directory that is not inside a git repository, flock available
_ng="$TEST_TEMP_DIR/dsclg-nogit"
mkdir -p "$_ng"
printf '# Changelog\n\nKeep a Changelog header.\n\n## [1.0.0]\n- first\n' > "$_ng/CHANGELOG.md"
_ng_before="$TEST_TEMP_DIR/dsclg-ng-before"
cp "$_ng/CHANGELOG.md" "$_ng_before"
_ng_gitrc=0
( cd "$_ng" && GIT_CEILING_DIRECTORIES="$TEST_TEMP_DIR" git rev-parse --git-dir >/dev/null 2>&1 ) || _ng_gitrc=$?
# When — the function is called
_ng_rc=0
_dsclg_call "$_ng" 1.0.1.7 "export GIT_CEILING_DIRECTORIES='$TEST_TEMP_DIR'" >"$TEST_TEMP_DIR/dsclg-ng-out" 2>&1 || _ng_rc=$?
_ng_out="$(cat "$TEST_TEMP_DIR/dsclg-ng-out")"
# Then — it exits non-zero, names the lock, and leaves the CHANGELOG unchanged
if [[ "$_ng_gitrc" -ne 0 && "$_ng_rc" -ne 0 ]]; then
    assert_pass "[DSCLG-15] CHANGELOG outside a git checkout: exits non-zero"
else
    assert_fail "[DSCLG-15] must fail closed outside git (gitrc=${_ng_gitrc} rc=${_ng_rc})"
fi
if [[ "$_ng_out" == *lock* ]]; then
    assert_pass "[DSCLG-15] output names the lock"
else
    assert_fail "[DSCLG-15] output must name the lock, got: ${_ng_out}"
fi
if cmp -s "$_ng_before" "$_ng/CHANGELOG.md"; then
    assert_pass "[DSCLG-15] CHANGELOG is byte-for-byte unchanged"
else
    assert_fail "[DSCLG-15] CHANGELOG changed outside a git checkout"
fi

# Given — a git repo whose CHANGELOG already holds V's section from a first call
_ix="$TEST_TEMP_DIR/dsclg-idem"; _dsclg_repo "$_ix"
_dsclg_call "$_ix" 1.0.1.8 >/dev/null 2>&1 || true
_ix_after_first="$TEST_TEMP_DIR/dsclg-idem-first.md"
cp "$_ix/CHANGELOG.md" "$_ix_after_first"
# When — the locked writer is called again for the same version
_ix_out="$(cd "$_ix" && bash -c '
    source "$1/scripts/lib/helpers.sh"; source "$2"
    rc=0
    _release_prepend_changelog "$3/CHANGELOG.md" "## [1.0.1.8]
- entry 1.0.1.8" "1.0.1.8" || rc=$?
    echo "RC=$rc SKIPPED=${_RELEASE_CHANGELOG_SKIPPED:-unset}"' _ "$REPO_ROOT" "$_dsclg_fn" "$_ix" 2>&1)"
# Then — idempotent skip: exit zero, reported skipped, CHANGELOG unchanged
assert_contains "[DSCLG-9] idempotent re-run through the locked writer exits 0 and is skipped" \
    "$_ix_out" "RC=0 SKIPPED=1"
if cmp -s "$_ix/CHANGELOG.md" "$_ix_after_first" && [[ "$(_dsclg_count "$_ix" '1\.0\.1\.8')" == "1" ]]; then
    assert_pass "[DSCLG-9] idempotent re-run leaves exactly one section, CHANGELOG unchanged"
else
    assert_fail "[DSCLG-9] idempotent re-run changed the CHANGELOG"
fi

# A flock shim that records its arguments, then runs the real flock.
_wt_shim="$TEST_TEMP_DIR/dsclg-flock-shim"
mkdir -p "$_wt_shim"
_wt_real="$(command -v flock || true)"
[[ -n "$_wt_real" ]] || assert_fail "DSCLG-12/13 setup: a real flock is installed"
cat > "$_wt_shim/flock" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "\$DSCLG_FLOCK_LOG"
exec "$_wt_real" "\$@"
EOF
chmod +x "$_wt_shim/flock"

# _dsclg_wait_arg <log>: the seconds given to flock -w (-w N or -wN), empty if none.
_dsclg_wait_arg() {
    local line
    while IFS= read -r line; do
        if [[ "$line" =~ (^|[[:space:]])-w[[:space:]]*([0-9]+)([[:space:]]|$) ]]; then
            printf '%s' "${BASH_REMATCH[2]}"
            return 0
        fi
    done < "$1"
    return 0
}

# Given — ZBUILD_CHANGELOG_LOCK_WAIT is 7
_w7="$TEST_TEMP_DIR/dsclg-wait7"; _dsclg_repo "$_w7"
_w7_log="$TEST_TEMP_DIR/dsclg-wait7.log"; : > "$_w7_log"
# When — the function is called
_w7_rc=0
_dsclg_call "$_w7" 1.0.1.10 "export DSCLG_FLOCK_LOG='$_w7_log' PATH='$_wt_shim':\"\$PATH\" ZBUILD_CHANGELOG_LOCK_WAIT=7" \
    >/dev/null 2>&1 || _w7_rc=$?
# Then — flock was given a 7 second wait, and the call exits zero
assert_eq "[DSCLG-12] the lock wait flock is given is 7 seconds" "7" "$(_dsclg_wait_arg "$_w7_log")"
if [[ "$_w7_rc" -eq 0 && "$(_dsclg_count "$_w7" '1\.0\.1\.10')" == "1" ]]; then
    assert_pass "[DSCLG-12] call with a 7 second wait exits zero and writes the section"
else
    assert_fail "[DSCLG-12] call with wait 7 failed (rc=${_w7_rc})"
fi

# Given — ZBUILD_CHANGELOG_LOCK_WAIT is unset
_wd="$TEST_TEMP_DIR/dsclg-waitdef"; _dsclg_repo "$_wd"
_wd_log="$TEST_TEMP_DIR/dsclg-waitdef.log"; : > "$_wd_log"
# When — the function is called
_wd_rc=0
_dsclg_call "$_wd" 1.0.1.11 "unset ZBUILD_CHANGELOG_LOCK_WAIT; export DSCLG_FLOCK_LOG='$_wd_log' PATH='$_wt_shim':\"\$PATH\"" \
    >/dev/null 2>&1 || _wd_rc=$?
# Then — flock was given a 30 second wait, and the call exits zero
assert_eq "[DSCLG-13] the default lock wait flock is given is 30 seconds" "30" "$(_dsclg_wait_arg "$_wd_log")"
if [[ "$_wd_rc" -eq 0 && "$(_dsclg_count "$_wd" '1\.0\.1\.11')" == "1" ]]; then
    assert_pass "[DSCLG-13] call with the default wait exits zero and writes the section"
else
    assert_fail "[DSCLG-13] call with default wait failed (rc=${_wd_rc})"
fi

cleanup_test_env
print_test_results
exit $((FAIL > 0))
