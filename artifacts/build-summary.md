## build — pass

- changed scripts/release.sh (+5 / -7)

- over 1 pass(es), 1 iteration(s)
- answered: DSCLG-10: wrong — the test is wrong: tests/integration/release-sh-test.sh: its blocked-caller detection builds a `ps -p` list with leading and doubled commas, which procps-ng 4.0.4 rejects as an improper list. The holder is never released and the caller times out at 30 seconds, so the check cannot pass whatever the code does.
- answered: DSCLG-2: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — outside git it writes unlocked, so the file reaches this assertion and it passes.
- answered: DSCLG-3: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — the file now reaches this assertion and it passes.
- answered: DSCLG-4: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — the file now reaches this assertion and it passes.
- answered: DSCLG-7: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — the file now reaches this assertion and it passes.
- answered: TEFND-3: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — a CHANGELOG outside git is written unlocked, so the file no longer stops after SPEC-10.
- answered: TEFND-4: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-notes-coverage-test.sh` passes.
- answered: TEFND-5: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-orchestrates-docs-test.sh` passes.
- answered: TEFND-6: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-sh-apply-test.sh` passes.
- answered: TEFND-7: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-sh-cadence-test.sh` passes.
- answered: TEFND-8: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-sh-scheduled-test.sh` passes.
- answered: TEFND-9: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-sh-ship-idempotent-test.sh` passes.
- answered: TEFND-10: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-sh-ship-test.sh` passes.
- answered: TEFND-11: wrong — the test is wrong: tests/integration/release-sh-test.sh: the early stop after SPEC-10 T2 is fixed by the code change. The one remaining failure is the broken `ps` detection in the DSCLG-10 test.
- answered: TEFND-12: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — `release-wrapper-test.sh` passes.
- answered: IAFND-1: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — the DSCLG-2 test now runs and passes.
- answered: IAFND-2: done — scripts/release.sh | `if [[ -n "$_gd" ]]; then` — the newest-first test now runs and passes.
- answered: IAFND-3: wrong — the test is wrong: tests/integration/release-sh-test.sh: the no-git-dir failure is fixed, and the release and ship tests listed above pass. The only red check is DSCLG-10, which cannot pass because of its `ps` detection.
- not answered: TAFND-11
- not answered: TAFND-5
- not answered: TAFND-6
- not answered: TAFND-7
- step 1.1: done — scripts/release.sh | if [[ -n "$_gd" ]]; then
- step 2.1: not needed — the ADR-041 amendment was written on an earlier pass, and this pass changed nothing in it.
