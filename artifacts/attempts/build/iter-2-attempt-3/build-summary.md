## build — pass

- changed no file

- over 1 pass(es), 1 iteration(s)
- answered: TEFND-13: wrong — not reproduced: ran `tests/integration/release-sh-test.sh`, DSCLG-10 passes.
- answered: TEFND-14: wrong — not reproduced: ran `tests/integration/release-sh-test.sh`, all 54 tests pass.
- answered: IAFND-4: wrong — not reproduced: tests/integration/release-sh-test.sh | `_blocked="$(ps -e -o pid=,stat=,args= | awk -v s="$_desc " 'index(s, " "$1" ") && $2 ~ /^S/ && $0 ~ /flock/' || true)"` — the `ps -p` line it cites is gone, and the file passes in full.
- step 1.1: done — scripts/release.sh | if [[ -n "$_gd" ]]; then
- step 2.1: not needed — docs/adr/ADR-041-flock-serialization-chokepoint.md already has the amendment from an earlier pass, and this pass changed nothing in it.
