#!/usr/bin/env bash
# tests/lib/repo-tests-fixture.sh — test commands for a fixture repository
# (ADR-078 §1): its own runner, so a check that runs a SPEC's tests with
# `run_some` and reads `results` (ADR-078 §5) has something to run.
#
#   zb_fixture_repo_tests <repo> [log] — writes .zbuild/config.yaml and the
#       runner .zbuild/fixture-run.sh, and commits them on the branch checked
#       out. With <log>, the runner adds each file's absolute path to it as it
#       runs the file.
#
# The runner runs each test file (a .py with python3, any other with bash),
# prints its output, as a runner does, and writes one result line per test:
#   - a file that prints lines in the result form reports itself: those lines
#     are its results, and nothing else is inferred for it;
#   - a printed line with ✓ or ✗ and a tag ([<id>] or [#<issue>/<id>]) is that
#     tag's test, passed or failed;
#   - a file that printed neither: each tag it holds is a test, passed when the
#     file exited 0, else failed;
#   - a file that printed some: each tag it holds that no line named is
#     not-built when the file exited non-zero.
# It exits 1 when it wrote a failed or not-built line, 0 otherwise.
#
# Sourced by tests: no set -euo pipefail.

[[ -n "${_ZB_TEST_REPO_TESTS_FIXTURE_LOADED:-}" ]] && return 0
_ZB_TEST_REPO_TESTS_FIXTURE_LOADED=1

zb_fixture_repo_tests() {
    local repo="$1" log=""
    [[ -n "${2:-}" ]] && printf -v log '%q' "$2"
    mkdir -p "$repo/.zbuild" || return 1
    printf '%s\n' 'test:' '  build: ""' '  run: bash .zbuild/fixture-run.sh' \
        '  run_some: bash .zbuild/fixture-run.sh {files}' '  results: cat .zbuild/.fixture-results' \
        > "$repo/.zbuild/config.yaml"
    cat > "$repo/.zbuild/fixture-run.sh" <<'EOF'
#!/usr/bin/env bash
# A fixture repository's test runner: see tests/lib/repo-tests-fixture.sh.
out=.zbuild/.fixture-results; : > "$out"
tre='\[(#[0-9]+/)?[A-Z][A-Z0-9]*-[0-9]+\]'
for f in "$@"; do
    log=__LOG__; [[ -z "$log" ]] || printf '%s\n' "$PWD/$f" >> "$log"
    if [[ "$f" == *.py ]]; then o="$(python3 "$f" 2>&1)"; else o="$(bash "$f" 2>&1)"; fi; rc=$?
    printf '%s\n' "$o"
    named=" "; own=0
    while IFS= read -r l; do
        if [[ "$l" =~ ^(passed|failed|skipped|not-built)$'\t' ]]; then printf '%s\n' "$l" >> "$out"; own=2; continue; fi
        [[ "$l" == *✓* || "$l" == *✗* ]] && [[ "$l" =~ $tre ]] || continue
        st=passed; [[ "$l" == *✗* ]] && st=failed
        printf '%s\t%s\t%s%s\n' "$st" "$f" "${BASH_REMATCH[0]}" "${l#*"${BASH_REMATCH[0]}"}" >> "$out"
        named+="${BASH_REMATCH[0]} "; own=1
    done <<< "$o"
    (( own == 2 )) && continue
    while IFS= read -r t; do
        [[ -n "$t" && "$named" != *" $t "* ]] || continue
        named+="$t "
        if (( own == 0 )); then
            if (( rc == 0 )); then printf 'passed\t%s\t%s\n' "$f" "$t" >> "$out"; else printf 'failed\t%s\t%s\n' "$f" "$t" >> "$out"; fi
        elif (( rc != 0 )); then printf 'not-built\t%s\t%s\n' "$f" "$t" >> "$out"
        fi
    done < <(grep -oE "$tre" "$f" 2>/dev/null)
done
# A test that failed makes the run exit 1, as a runner's does.
grep -qE $'^(failed|not-built)\t' "$out" && exit 1
exit 0
EOF
    local body; body="$(cat "$repo/.zbuild/fixture-run.sh")"
    printf '%s\n' "${body//__LOG__/${log:-\"\"}}" > "$repo/.zbuild/fixture-run.sh"
    git -C "$repo" add .zbuild/config.yaml .zbuild/fixture-run.sh >/dev/null 2>&1 \
        && git -C "$repo" -c user.email=t@e.st -c user.name=t commit -q -m "test commands" >/dev/null 2>&1
}
