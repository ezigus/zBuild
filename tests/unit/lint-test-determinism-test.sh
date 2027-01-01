#!/usr/bin/env bash
# Tests: scripts/lib/lint-test-determinism.sh (ADR-012 amendment 2026-11-08,
# "tests are deterministic").
#
# A test never depends on a remote service or on a clock. In tests/ and in each
# plugin's tests/, the lint fails on:
#   T1  a call to gh, claude, curl or wget in a file that installs no mock for it
#   T2  ...and passes when the file installs one (mock_gh, mock_binary gh, a
#       script written to <dir>/bin/gh, install_envelope_mock_claude, ...)
#   T3  a call by absolute path (/usr/bin/curl), which goes past any mock
#   T4  text that only mentions the name: comments, strings, heredoc bodies
#       (where mocks are written), `command -v gh`
#   T5  a `sleep` followed, within three commands, by a `kill` (sleep-then-kill)
#   T6  ...and passes a poll loop, a background sleeper (`sleep 30 &`), `kill -0`
#       (a liveness check) and a kill further away
#   T7  a line marked `# determinism-ok: <reason>` passes; a mark with no reason
#       fails
#   T8  files outside tests/ and plugins/*/tests/ are not scanned
#   T9  the baseline: a listed finding passes, a new finding fails, a listed
#       finding that is gone fails (the list only shrinks)
#   T10 the real tree passes, and `npm run lint` runs the lint
#   T12 (#2630, ADR-012) a test that redefines a function our own code defines
#       (under core/, plugins/ outside its tests, or scripts/) fails, naming the
#       file, the line and the function — a fake of our own code tests the fake
#   T13 ...and passes: our innermost wrapper around an outside service on the
#       allowed list (config/test-fake-wrappers.txt), in either form of a
#       definition; a function no production file defines; a definition in a
#       heredoc (a fake plugin written to disk); a spy that calls the original
#       (`<f>_orig "$@"`, `_real_<f>`); a define-if-missing guard (`declare -F
#       f || f() {…}`); and a line marked `# determinism-ok: <reason>`. A
#       definition after another command on its line is still read.
#   T14 the baseline holds such findings from before the rule, and only shrinks
#   T15 (#2881, ADR-012 §3) a stand-in is a function the test loads: one defined
#       in a file the test sources, or a file sourced from there. A test that
#       loads no file defining the name, or only runs it as a program, passes;
#       one that loads it through a helper, or by a path the lint cannot read,
#       fails; so does a helper defining it that a test loads with it
#   T11 a test that reads the clock to see how long something took ($SECONDS,
#       date +%s) fails; a mention in a comment or string does not (#2525: on
#       #1805 run 43093018140 a busy machine made a 15 s bound 16 s)
#   T16 (ADR-012 §3) a test that signals a process (any signal but 0) and
#       never calls wait_for_exit fails, naming its first signal; one that calls
#       it passes. The baseline holds such files from before the rule
#   T17 (ADR-012 §3) a test never waits a limit out: under the runner every limit
#       is clock-free, and a test that clears that mode (unsets _ZB_TEST_NO_CLOCK,
#       empties it, or runs a program without it) fails, naming its line. Setting
#       it to a folder, text, and a marked line pass
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"
# shellcheck source=../../scripts/lib/timeout-cmd.sh
source "$REPO_ROOT/scripts/lib/timeout-cmd.sh"

print_test_header "lint-test-determinism — tests depend on no remote service and no clock"
setup_test_env "lint-test-determinism"
_test_cleanup_hook() { cleanup_test_env; }

LINT="$REPO_ROOT/scripts/lib/lint-test-determinism.sh"

# _lint <file under root> <body> [baseline] — run the lint on a fresh tree
# holding one file with that body (and that baseline); print `rc=<rc>` then the
# lint's output.
_lint() {
    local root; root="$(mktemp -d "$TEST_TEMP_DIR/root.XXXXXX")" || { printf 'no temp folder\n' >&2; exit 1; }
    mkdir -p "$root/${1%/*}" "$root/config"
    printf '#!/usr/bin/env bash\n%s\n' "$2" > "$root/$1"
    [[ -n "${3:-}" ]] && printf '%s\n' "$3" > "$root/config/test-determinism-baseline.txt"
    local out rc=0
    out="$(bash "$LINT" "$root" 2>&1)" || rc=$?
    printf 'rc=%s\n%s\n' "$rc" "$out"
}
_rc() { local o; o="$(_lint "$@")"; printf '%s' "${o%%$'\n'*}"; }
U=tests/unit/x-test.sh

print_test_section "T1: a remote call with no mock fails"
_t1="$(_lint "$U" 'gh pr view 12 --json title')"
assert_eq "[T1] gh with no mock fails" "rc=1" "${_t1%%$'\n'*}"
assert_contains "[T1] the failure names the file and line" "$_t1" "tests/unit/x-test.sh:2"
assert_contains "[T1] ...and the command" "$_t1" "gh"
assert_eq "[T1] claude"           "rc=1" "$(_rc "$U" 'out="$(claude -p "hi")"')"
assert_eq "[T1] curl"             "rc=1" "$(_rc "$U" 'curl -s https://example.com')"
assert_eq "[T1] wget"             "rc=1" "$(_rc "$U" 'wget -q https://example.com')"
assert_eq "[T1] after &&"         "rc=1" "$(_rc "$U" 'true && gh issue list')"
assert_eq "[T1] after if"         "rc=1" "$(_rc "$U" 'if gh auth status; then :; fi')"
assert_eq "[T1] in a plugin's tests/" "rc=1" "$(_rc plugins/tool/x/tests/x-test.sh 'gh pr list')"
assert_eq "[T1] in tests/integration/" "rc=1" "$(_rc tests/integration/x-test.sh 'gh pr list')"

print_test_section "T2: a remote call the file mocks passes"
assert_eq "[T2] mock_gh"          "rc=0" "$(_rc "$U" $'mock_gh \'echo ok\'\ngh pr view 12')"
assert_eq "[T2] mock_binary gh"   "rc=0" "$(_rc "$U" $'mock_binary "gh" \'echo ok\'\ngh pr view 12')"
assert_eq "[T2] a script written to bin/gh" "rc=0" \
    "$(_rc "$U" $'printf \'#!/bin/sh\\n\' > "$TEST_TEMP_DIR/bin/gh"\ngh pr view 12')"
assert_eq "[T2] install_envelope_mock_claude" "rc=0" \
    "$(_rc "$U" $'install_envelope_mock_claude ok\nclaude -p hi')"
assert_eq "[T2] a mock of gh does not cover curl" "rc=1" \
    "$(_rc "$U" $'mock_gh \'echo ok\'\ncurl -s https://example.com')"

print_test_section "T3: a call by absolute path fails, mock or not"
assert_eq "[T3] /usr/bin/curl"    "rc=1" "$(_rc "$U" $'mock_anthropic_api\n/usr/bin/curl -s https://example.com')"
assert_eq "[T3] /usr/local/bin/gh" "rc=1" "$(_rc "$U" $'mock_gh x\n/usr/local/bin/gh pr list')"
assert_eq "[T3] a path with a hyphen in it (review on #2500)" "rc=1" \
    "$(_rc "$U" $'mock_gh x\n/opt/my-tool/bin/gh pr list')"

print_test_section "T4: mentions of the name pass"
assert_eq "[T4] a comment"        "rc=0" "$(_rc "$U" '# gh pr create used to refuse here')"
assert_eq "[T4] a trailing comment" "rc=0" "$(_rc "$U" 'x=1  # then gh pr view')"
assert_eq "[T4] a string"         "rc=0" "$(_rc "$U" 'echo "run gh pr view to see it"')"
assert_eq "[T4] single quotes"    "rc=0" "$(_rc "$U" "assert_contains x \"\$o\" 'gh pr create'")"
assert_eq "[T4] a heredoc body (where a mock is written)" "rc=0" \
    "$(_rc "$U" $'cat > "$d/curl" <<\'EOF\'\n#!/usr/bin/env bash\nexec /usr/bin/curl "$@"\nEOF')"
assert_eq "[T4] command -v gh"    "rc=0" "$(_rc "$U" 'command -v gh >/dev/null || exit 0')"
assert_eq "[T4] a name that contains it" "rc=0" "$(_rc "$U" 'ghost=1; curly_brace x; claude_mock y')"

print_test_section "T5: sleep-then-kill fails"
_t5="$(_lint "$U" $'( run_push ) &\npid=$!\nsleep 0.1\nkill -KILL "$pid" 2>/dev/null || true')"
assert_eq "[T5] sleep, then kill" "rc=1" "${_t5%%$'\n'*}"
assert_contains "[T5] the failure names the sleep's line" "$_t5" "tests/unit/x-test.sh:4"
assert_eq "[T5] ...with a command between" "rc=1" \
    "$(_rc "$U" $'sleep 1\necho waiting\nkill -TERM "$pid"')"
assert_eq "[T5] ...indented, in an if" "rc=1" \
    "$(_rc "$U" $'if ready; then\n    sleep 1\n    kill -TERM "$pid"\nfi')"

print_test_section "T6: waiting on a condition passes"
assert_eq "[T6] a one-line poll loop" "rc=0" \
    "$(_rc "$U" $'for _ in $(seq 1 100); do [[ -s "$f" ]] && break; sleep 0.05; done\nkill -TERM "$pid"; wait_for_exit "$pid"')"
assert_eq "[T6] a multi-line poll loop" "rc=0" \
    "$(_rc "$U" $'while [[ ! -s "$f" ]]; do\n    sleep 0.1\ndone\nkill -TERM "$pid"; wait_for_exit "$pid"')"
assert_eq "[T6] a background sleeper" "rc=0" "$(_rc "$U" $'sleep 30 &\np=$!\nkill "$p"; wait_for_exit "$p"')"
assert_eq "[T6] kill -0 is a liveness check" "rc=0" \
    "$(_rc "$U" $'sleep 0.2\nkill -0 "$pid" && alive=1')"
assert_eq "[T6] ...and so is kill -s 0 (review on #2500)" "rc=0" \
    "$(_rc "$U" $'sleep 0.2\nkill -s 0 "$pid" && alive=1')"
assert_eq "[T6] a kill more than three commands later" "rc=0" \
    "$(_rc "$U" $'sleep 1\na\nb\nc\nkill "$pid"; wait_for_exit "$pid"')"

print_test_section "T7: the determinism-ok mark"
assert_eq "[T7] a mark with a reason on the sleep passes" "rc=0" \
    "$(_rc "$U" $'sleep 0.3  # determinism-ok: asserts nothing happens in 0.3s\nkill -KILL "$p"; wait_for_exit "$p"')"
assert_eq "[T7] ...or on the kill" "rc=0" \
    "$(_rc "$U" $'sleep 0.3\nkill -KILL "$p"; wait_for_exit "$p"  # determinism-ok: clean-up only')"
assert_eq "[T7] ...or on a remote call" "rc=0" \
    "$(_rc "$U" 'gh --version  # determinism-ok: a local version query')"
assert_eq "[T7] a mark with no reason fails" "rc=1" \
    "$(_rc "$U" 'gh pr list  # determinism-ok:')"

print_test_section "T8: only tests are scanned"
assert_eq "[T8] scripts/ is not a test" "rc=0" "$(_rc scripts/lib/x.sh 'gh pr list')"
assert_eq "[T8] a plugin's own code is not a test" "rc=0" "$(_rc plugins/tool/x/plugin.sh $'sleep 1\nkill "$p"')"

print_test_section "T9: the baseline only shrinks"
_body=$'sleep 0.1\nkill -KILL "$pid"; wait_for_exit "$pid"'
assert_eq "[T9] a listed finding passes" "rc=0" \
    "$(_rc "$U" "$_body" $'# header\nsleep-kill|tests/unit/x-test.sh|sleep 0.1')"
_t9="$(_lint "$U" "$_body"$'\ngh pr list' $'sleep-kill|tests/unit/x-test.sh|sleep 0.1')"
assert_eq "[T9] a new finding in a listed file fails" "rc=1" "${_t9%%$'\n'*}"
assert_contains "[T9] ...naming the new one" "$_t9" "tests/unit/x-test.sh:4"
_t9s="$(_lint "$U" 'echo fixed' $'sleep-kill|tests/unit/x-test.sh|sleep 0.1')"
assert_eq "[T9] a listed finding that is gone fails" "rc=1" "${_t9s%%$'\n'*}"
assert_contains "[T9] ...telling you to remove the entry" "$_t9s" "remove"

print_test_section "T11: a test reads no clock"
assert_eq "[T11] \$SECONDS read to time something fails" "rc=1" "$(_rc "$U" $'_t0=$SECONDS\nrun_it\n_took=$(( SECONDS - _t0 ))')"
assert_contains "[T11] ...saying why" "$(_lint "$U" '_t0=$SECONDS')" "reads the clock"
assert_eq "[T11] date +%s fails" "rc=1" "$(_rc "$U" 'start="$(date +%s)"')"
assert_eq "[T11] a comment that mentions SECONDS passes" "rc=0" "$(_rc "$U" '# the old test read $SECONDS here')"
assert_eq "[T11] a line marked determinism-ok passes" "rc=0" "$(_rc "$U" '_t0=$SECONDS  # determinism-ok: a run id, not a timing')"

# _lint_own <test body> [baseline] — a tree with our own code (core/, scripts/,
# a plugin), the allowed wrappers, and one test file whose line 2 is $_OWN_LOAD
# (by default it sources all three) and line 3 the body; `rc=<rc>` then the output.
_OWN_ALL='R="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"; source "$R/core/x/x.sh"; source "$R/scripts/lib/y.sh"; source "$R/plugins/agent/p/lib/p.sh"'
_OWN_LOAD="$_OWN_ALL" _OTHER_TEST=""
_lint_own() {
    local root; root="$(mktemp -d "$TEST_TEMP_DIR/own.XXXXXX")" || { printf 'no temp folder\n' >&2; exit 1; }
    mkdir -p "$root/core/x" "$root/scripts/lib" "$root/plugins/agent/p/lib" "$root/plugins/agent/p/tests" "$root/tests/unit" "$root/tests/lib" "$root/config"
    printf 'z_only() { :; }\n' > "$root/scripts/lib/z.sh"
    printf '%s\n' '_D="${BASH_SOURCE[0]%/*}"' 'source "$_D/y.sh"' > "$root/scripts/lib/w.sh"
    printf '%s\n' 'source "${BASH_SOURCE[0]%/*}/../../core/x/x.sh"' > "$root/tests/lib/h.sh"
    printf 'engine_step() { :; }\n' > "$root/tests/lib/stub.sh"
    # Our code that loads a file chosen when it runs, and one that loads each
    # file of a folder by a name in a variable.
    printf '%s\n' 'zb_load() { local f="$1"; source "$f"; }' > "$root/scripts/lib/loader.sh"
    mkdir -p "$root/scripts/lib/prov"; printf 'prov_call() { :; }\n' > "$root/scripts/lib/prov/a.sh"
    printf '%s\n' 'for p in a; do source "${BASH_SOURCE[0]%/*}/prov/$p.sh"; done' > "$root/scripts/lib/provs.sh"
    # Our code that loads fixed files of ours through a for list, and through a
    # variable set with a default.
    printf '%s\n' 'for _d in "${BASH_SOURCE[0]%/*}/../../core/x/x.sh" \' '         "${BASH_SOURCE[0]%/*}/z.sh"; do' '    source "$_d"' 'done' > "$root/scripts/lib/forlist.sh"
    printf '%s\n' '_y="${ROOT:-$(cd "${BASH_SOURCE[0]%/*}" && pwd)}/y.sh"' 'source "$_y"' > "$root/scripts/lib/dflt.sh"
    # A helper shaped as the repo's test helpers: it sources by $(cd …; pwd)/…,
    # and names a file in an error text.
    printf '%s\n' 'source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/w.sh" || exit 1' \
        '_need() { echo "engine_step: not loaded (source core/x/x.sh first)" >&2; }' \
        "_mk() { printf 'source \"%s\"; z_only' \"\$1\" > \"\$2\"; }" > "$root/tests/lib/th.sh"
    printf 'engine_step() {\n    :\n}\nengine_tick() { :; }\n' > "$root/core/x/x.sh"
    printf 'route_to_model() { :; }\nhelper_join() { :; }\n_route_call_claude() { :; }\n_check() { :; }\nmy.step() { :; }\n' > "$root/scripts/lib/y.sh"
    printf 'p_run() { :; }\n' > "$root/plugins/agent/p/lib/p.sh"
    printf 'test_only_helper() { :; }\n' > "$root/plugins/agent/p/tests/helpers.sh"
    printf '%s\n' '# Our innermost wrappers around outside services: a test may fake these.' _route_call_claude > "$root/config/test-fake-wrappers.txt"
    printf '#!/usr/bin/env bash\n%s\n%s\n' "$_OWN_LOAD" "$1" > "$root/tests/unit/own-test.sh"
    [[ -z "${_OTHER_TEST:-}" ]] || printf '#!/usr/bin/env bash\n%s\n' "$_OTHER_TEST" > "$root/tests/unit/other-test.sh"
    [[ -n "${2:-}" ]] && printf '%s\n' "$2" > "$root/config/test-determinism-baseline.txt"
    local out rc=0
    # Bounded: a lint that never ends fails here, never holds the suite.
    _acceptance_timeout_prefix 120 5; out="$(zb_timeout_run _ACCEPTANCE_TOUT bash "$LINT" "$root" 2>&1)" || rc=$?
    printf 'rc=%s\n%s\n' "$rc" "$out"
}

print_test_section "T12: a test that fakes our own code fails"
_t12="$(_lint_own 'engine_step() { return 0; }')"
assert_eq "[T12] a function core/ defines, redefined in a test, fails" "rc=1" "${_t12%%$'\n'*}"
assert_contains "[T12] ...naming the file and line" "$_t12" "tests/unit/own-test.sh:3"
assert_contains "[T12] ...and the function" "$_t12" "engine_step"
assert_eq "[T12] one scripts/ defines" "rc=1" "$(_t="$(_lint_own 'helper_join () { echo x; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] one a plugin defines" "rc=1" "$(_t="$(_lint_own 'function p_run { :; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] a definition after another command on its line" "rc=1" "$(_t="$(_lint_own 'x=1; engine_step() { :; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] a guard joined by && replaces it" "rc=1" "$(_t="$(_lint_own 'declare -F engine_step >/dev/null && engine_step() { :; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] a guard on another command is no guard" "rc=1" "$(_t="$(_lint_own 'declare -F engine_step >/dev/null || true; engine_step() { :; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] an _orig name outside the body is no spy" "rc=1" "$(_t="$(_lint_own 'engine_step_orig=1; engine_step() { :; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T12] a wrapper that is ours but not on the list (the model call above redaction)" "rc=1" "$(_t="$(_lint_own 'route_to_model() { :; }')"; printf '%s' "${_t%%$'\n'*}")"
_no_own() { local _t; _t="$(_lint_own "$2")"; assert_eq "[T12] $1" "rc=1" "${_t%%$'\n'*}"; }
# Follow-ups on #2632: a guard's redirections, a spy's call, a name read as text.
_no_own "a guard joined by && after its redirections" 'declare -F engine_step >/dev/null 2>&1 && engine_step() { :; }'
_no_own "a guard with redirections on another command" 'declare -F engine_step >/dev/null 2>&1 || true; engine_step() { :; }'
_no_own "a body that only holds orig/real inside a longer word is no spy" 'engine_step() { echo realistic; _original_step; }'
_no_own "a body that reads a variable named _real_ is no spy" 'engine_step() { _t=$_real_tier; }'
_no_own "...nor one that reads \${_orig_...}" 'engine_step() { _t=${_orig_tier:-x}; }'
_no_own "a body that names the copy as an argument does not call it" 'engine_step() { echo _orig_engine_step; }'
_no_own "a body that sets a variable named _orig_ does not call it" 'engine_step() { _orig_rc=0; return 0; }'
_no_own "...nor one that counts in a _real_ variable" 'engine_step() { _real_calls=$((_real_calls + 1)); return 0; }'
_no_own "...nor one that adds to an array named _orig_" 'engine_step() { _orig_seen+=(x); _orig_map[k]=1; return 0; }'
_no_own "...nor a variable set after the definition, on its line" 'engine_step() { return 0; }; engine_step_orig=1'
_no_own "a guard for another function whose name a . would match" 'declare -F myxstep >/dev/null || my.step() { :; }'

print_test_section "T13: what a test may define"
_ok_own() { local _t; _t="$(_lint_own "$2")"; assert_eq "[T13] $1" "rc=0" "${_t%%$'\n'*}"; }
_ok_own "our innermost wrapper around an outside service, on the allowed list" '_route_call_claude() { printf "%s" "$REPLY"; }'
_ok_own "...written with the function keyword" 'function _route_call_claude { :; }'
_ok_own "a spy that calls the original" 'engine_step() { printf x >> "$LOG"; engine_step_orig "$@"; }'
_ok_own "a spy that calls the real one" 'helper_join() { _real_helper_join "$@"; }'
_ok_own "a spy through _orig_<f>" 'engine_step() { printf x >> "$L"; _orig_engine_step "$@"; }'
_ok_own "a spy through a prefixed _orig_ copy" 'engine_step() { _N=1; _m12_orig_engine_step "$@"; }'
_ok_own "a spy through a short _real copy" 'engine_step() { printf x >> "$L"; _es_real "$@"; }'
_ok_own "a spy that calls its copy in a test (if, while: where the lint reads any command)" 'engine_step() { if _orig_engine_step "$@"; then :; fi; }'
_ok_own "a spy that sets a variable after calling its copy" 'engine_step() { _orig_engine_step "$@"; x=1; }'
_ok_own "a test-local helper marked as one" '_check() { :; }   # determinism-ok: test-local helper'
_ok_own "a define-if-missing guard" 'declare -F engine_step >/dev/null || engine_step() { :; }'
_ok_own "a guard that silences declare's output and errors (the repo's form)" 'declare -F engine_step >/dev/null 2>&1 || engine_step() { :; }'
_ok_own "...or both at once" 'declare -F engine_step &>/dev/null || engine_step() { :; }'
_ok_own "a guard for a name with a ." 'declare -F my.step >/dev/null || my.step() { :; }'
_ok_own "a function no production file defines" 'my_case() { :; }'
_ok_own "a test helper a plugin's tests define" 'test_only_helper() { :; }'
_ok_own "a definition in a heredoc (a fake plugin written to disk)" "cat > \"\$d/plugin.sh\" <<'PL'
p_run() { :; }
PL"
_ok_own "a line marked with a reason" 'engine_step() { :; }   # determinism-ok: the hook under test is the caller'

print_test_section "T14: the baseline"
assert_eq "[T14] a listed finding passes" "rc=0" \
    "$(_t="$(_lint_own 'engine_step() { return 0; }' 'own-code|tests/unit/own-test.sh|engine_step() { return 0; }')"; printf '%s' "${_t%%$'\n'*}")"
assert_eq "[T14] a listed finding that is gone fails" "rc=1" \
    "$(_t="$(_lint_own 'true' 'own-code|tests/unit/own-test.sh|engine_step() { return 0; }')"; printf '%s' "${_t%%$'\n'*}")"

print_test_section "T15: a stand-in is a function the test loads"
_load() { local _t; _OWN_LOAD="$3"; _t="$(_lint_own "$4")"; _OWN_LOAD="$_OWN_ALL"; assert_eq "[T15] $1" "$2" "${_t%%$'\n'*}"; }
_R='R="$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)"; '
_load "a test that loads no file of ours may name a helper as our code names a function" "rc=0" ':' 'engine_step() { :; }'
_load "...nor does running the file as a program load it" "rc=0" "${_R}bash \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "...nor sourcing another file of ours that does not define it" "rc=0" "${_R}source \"\$R/scripts/lib/z.sh\"" 'engine_step() { :; }'
_load "...nor sourcing another file of ours by \$(cd …; pwd)/<path>, as the test helpers do" "rc=0" 'source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/scripts/lib/z.sh" || exit 1' 'engine_step() { :; }'
_load "a test as the repo writes them, through a helper, may name a helper as a file it never loads names a function" "rc=0" "${_R}source \"\$R/tests/lib/th.sh\"" 'engine_step() { :; }'
_load "...and fails on a function that helper loads" "rc=1" "${_R}source \"\$R/tests/lib/th.sh\"" 'helper_join() { :; }'
_load "...nor a file held in a variable set to another file of ours" "rc=0" "${_R}_lib=\"\$R/scripts/lib/z.sh\"; source \"\$_lib\"" 'engine_step() { :; }'
_load "...nor a . in a list of words" "rc=0" "for _p in . '?' '!'; do :; done" 'engine_step() { :; }'
_load "a file held in a variable set to the file that defines it fails" "rc=1" "${_R}_lib=\"\$R/core/x/x.sh\"; source \"\$_lib\"" 'engine_step() { :; }'
_load "...nor our code that loads a file chosen when it runs" "rc=0" "${_R}source \"\$R/scripts/lib/loader.sh\"" 'engine_step() { :; }'
_load "...nor a file held in a variable set by \$(cd …; pwd)/<path>" "rc=0" "${_R}_lib=\"\$(cd \"\${BASH_SOURCE[0]%/*}\" && cd ../.. && pwd)/scripts/lib/z.sh\"; source \"\$_lib\"" 'engine_step() { :; }'
_load "a file our code loads from a folder by a name in a variable fails" "rc=1" "${_R}source \"\$R/scripts/lib/provs.sh\"" 'prov_call() { :; }'
_OTHER_TEST='for f in "$@"; do source "$f"; done'; _OWN_LOAD="${_R}source \"\$R/scripts/lib/z.sh\""
_t15c="$(_lint_own 'engine_step() { :; }')"; _OTHER_TEST="" _OWN_LOAD="$_OWN_ALL"
if [[ "$_t15c" == *"own-test.sh:3"* ]]; then assert_fail "[T15] a test file is not held to what a test that loads every file loads" "$_t15c"
else assert_pass "[T15] a test file is not held to what a test that loads every file loads"; fi
assert_contains "[T15] ...though a helper is (that test may load it)" "$_t15c" "tests/lib/stub.sh:1"
_load "a file sourced by a path relative to where the test stands fails" "rc=1" 'cd "${BASH_SOURCE[0]%/*}/../.." || exit 1; source core/x/x.sh' 'engine_step() { :; }'
_load "...also after a # inside quotes" "rc=1" "echo \"step #1\"; ${_R}source \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "...also a function copied out of the file with eval" "rc=1" "${_R}eval \"\$(sed -n '/^engine_step()/,/^}/p' \"\$R/core/x/x.sh\")\"" 'engine_tick() { :; }'
_load "...nor a source in a quoted script the test writes and runs" "rc=0" "printf '%s\\n' 'source \"\$impl\"; my_feature' > \"\$TEST_TEMP_DIR/run.sh\"" 'engine_step() { :; }'
_load "...nor one in a heredoc the test writes" "rc=0" "cat > \"\$TEST_TEMP_DIR/run.sh\" <<'EOF'
source \"\$impl\"
EOF" 'engine_step() { :; }'
_load "...also a source held in a variable set on an earlier line and run with eval" "rc=1" "${_R}LIB='source \"\$R/core/x/x.sh\"'
eval \"\$LIB\"" 'engine_step() { :; }'
_load "an eval loads what its own words name, never a file named before it on the line" "rc=0" "${_R}n=\"\$(wc -l < \"\$R/core/x/x.sh\")\"; eval \"echo \$n\"" 'engine_step() { :; }'
_load "an eval of code copied out of one file loads that file alone" "rc=0" "REPO_ROOT=\"\$(cd \"\${BASH_SOURCE[0]%/*}/../..\" && pwd)\"; eval \"\$(declare -f z_only 2>/dev/null || sed -n '/^z_only/,/^}/p' \"\$REPO_ROOT/scripts/lib/z.sh\")\"" 'engine_step() { :; }'
_load "an eval line naming a file by a variable ends, and loads that folder (forlist.sh there loads x.sh)" "rc=1" "${_R}for lib in z w; do eval \"\$(sed -n '/^z/p' \"\$R/scripts/lib/\$lib.sh\")\"; done" 'engine_step() { :; }'
_load "...nor a source in a comment" "rc=0" '# source "$f"' 'engine_step() { :; }'
_load "a file our code loads through a for list fails" "rc=1" "${_R}source \"\$R/scripts/lib/forlist.sh\"" 'engine_step() { :; }'
_load "...and one through a variable set with a default" "rc=1" "${_R}source \"\$R/scripts/lib/dflt.sh\"" 'helper_join() { :; }'
_load "the file that defines it, sourced by \$(cd …; pwd)/<path>, fails" "rc=1" 'source "$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; cd "../.." && pwd)/core/x/x.sh" || exit 1' 'engine_step() { :; }'
_load "two sources on one line are both read" "rc=1" "${_R}source \"\$R/scripts/lib/z.sh\"; source \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "a test that sources the file that defines it fails" "rc=1" "${_R}source \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "...also with ." "rc=1" "${_R}. \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "...also through a test helper that sources it" "rc=1" "${_R}source \"\$R/tests/lib/h.sh\"" 'engine_step() { :; }'
_load "...also through a file of ours that sources it" "rc=1" "${_R}source \"\$R/scripts/lib/w.sh\"" 'helper_join() { :; }'
_load "a source the lint cannot read counts as loading all our code" "rc=1" 'for f in "$@"; do source "$f"; done' 'engine_step() { :; }'
_load "...also a path with a nested default, read to its file" "rc=1" 'source "${X:-${BASH_SOURCE[0]%/*}/../..}/core/x/x.sh"' 'engine_step() { :; }'
_load "...also source -- <path>" "rc=1" "${_R}source -- \"\$R/core/x/x.sh\"" 'engine_step() { :; }'
_load "...also a source held in a quoted string and run with eval" "rc=1" "${_R}LIB='source \"\$R/core/x/x.sh\"'; eval \"\$LIB\"" 'engine_step() { :; }'
_load "a helper sourced by a path the lint cannot read, beside the file that defines it, fails" "rc=1" "${_R}source \"\$1\"; source \"\$R/core/x/x.sh\"" ':'
_load "a helper that defines it fails when a test sources it with the file that defines it" "rc=1" "${_R}source \"\$R/core/x/x.sh\"; source \"\$R/tests/lib/stub.sh\"" ':'
_OWN_LOAD="${_R}source \"\$R/core/x/x.sh\"; source \"\$R/tests/lib/stub.sh\""; _t15="$(_lint_own ':')"; _OWN_LOAD="$_OWN_ALL"
assert_contains "[T15] ...naming the helper's line" "$_t15" "tests/lib/stub.sh:1"

print_test_section "T16: a test that signals a process waits for it with wait_for_exit"
_t16="$(_lint "$U" $'( run_release ) &\npid=$!\nkill -TERM "$pid"\nwait "$pid"')"
assert_eq "[#2903/SPEC-3] a signal with no wait_for_exit in the file fails" "rc=1" "${_t16%%$'\n'*}"
assert_contains "[#2903/SPEC-3] ...naming the signal's line" "$_t16" "tests/unit/x-test.sh:4"
assert_contains "[#2903/SPEC-3] ...and wait_for_exit" "$_t16" "wait_for_exit"
assert_eq "[#2903/SPEC-3] ...also kill -s TERM" "rc=1" "$(_rc "$U" $'kill -s TERM "$pid"; wait "$pid"')"
assert_eq "[#2903/SPEC-3] ...also a group" "rc=1" "$(_rc "$U" $'kill -TERM -- -"$pid"')"
assert_eq "[#2903/SPEC-3] ...also kill with no signal named" "rc=1" "$(_rc "$U" $'kill "$pid"')"
assert_eq "[#2903/SPEC-3] a file that waits with wait_for_exit passes" "rc=0" \
    "$(_rc "$U" $'( run_release ) &\npid=$!\nkill -TERM "$pid"\nwait_for_exit "$pid" 200 0.05 || rc=$?')"
assert_eq "[#2903/SPEC-3] kill -0 is no signal" "rc=0" "$(_rc "$U" $'kill -0 "$pid" && alive=1')"
assert_eq "[#2903/SPEC-3] ...but a signal on the same line as kill -0 is one" "rc=1" "$(_rc "$U" $'kill -0 "$pid" && kill -TERM "$pid"')"
assert_eq "[#2903/SPEC-3] ...also after if kill -0" "rc=1" "$(_rc "$U" $'if kill -0 "$p"; then kill "$p"; fi')"
assert_eq "[#2903/SPEC-3] a kill in a comment or a string is none" "rc=0" "$(_rc "$U" $'# kill -TERM "$pid"\necho "kill -TERM it"')"
assert_eq "[#2903/SPEC-3] a marked signal passes" "rc=0" "$(_rc "$U" $'kill -TERM "$pid"  # determinism-ok: the process is not ours to reap')"
assert_eq "[#2903/SPEC-3] a listed one passes" "rc=0" \
    "$(_rc "$U" $'kill -TERM "$pid"' 'unwaited|tests/unit/x-test.sh|kill -TERM "$pid"')"

print_test_section "T17: a test never takes a limit off the runner's clock-free mode"
_t17="$(_lint "$U" 'unset _ZB_TEST_NO_CLOCK')"
assert_eq "[T17] a test that unsets the clock-free mode fails" "rc=1" "${_t17%%$'\n'*}"
assert_contains "[T17] the failure names the file and line" "$_t17" "tests/unit/x-test.sh:2"
assert_contains "[T17] ...and what it is" "$_t17" "clock"
assert_eq "[T17] emptying it fails" "rc=1" "$(_rc "$U" '_ZB_TEST_NO_CLOCK= bash "$RUNNER"')"
assert_eq "[T17] emptying it with quotes fails" "rc=1" "$(_rc "$U" 'export _ZB_TEST_NO_CLOCK=""')"
assert_eq "[T17] a program run without it fails" "rc=1" "$(_rc "$U" 'env -u _ZB_TEST_NO_CLOCK bash x')"
assert_eq "[T17] unsetting it by a quoted name fails" "rc=1" "$(_rc "$U" 'unset "_ZB_TEST_NO_CLOCK"')"
assert_eq "[T17] un-exporting it fails" "rc=1" "$(_rc "$U" 'export -n _ZB_TEST_NO_CLOCK')"
assert_eq "[T17] declaring it not exported fails" "rc=1" "$(_rc "$U" 'declare +x _ZB_TEST_NO_CLOCK')"
assert_eq "[T17] a program run with an empty environment fails" "rc=1" "$(_rc "$U" 'env -i PATH="$PATH" bash x')"
assert_eq "[T17] ...one that hands the mode on passes" "rc=0" "$(_rc "$U" 'env -i PATH="$PATH" _ZB_TEST_NO_CLOCK="${_ZB_TEST_NO_CLOCK:-}" bash x')"
assert_eq "[T17] setting it to a folder passes" "rc=0" "$(_rc "$U" 'export _ZB_TEST_NO_CLOCK="$d"')"
assert_eq "[T17] in a comment or a heredoc it passes" "rc=0" \
    "$(_rc "$U" $'# unset _ZB_TEST_NO_CLOCK\ncat > f <<EOF\nunset _ZB_TEST_NO_CLOCK\nEOF')"
assert_eq "[T17] a marked line passes" "rc=0" \
    "$(_rc "$U" 'unset _ZB_TEST_NO_CLOCK  # determinism-ok: it tests the timer'"'"'s own clock')"

print_test_section "T10: the real tree"
assert_contains "[T10] npm run lint runs it" \
    "$(jq -r '.scripts.lint' "$REPO_ROOT/package.json")" "bash scripts/lib/lint-test-determinism.sh"

cleanup_test_env
print_test_results
exit $((FAIL > 0))
