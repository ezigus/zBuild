## build — pass

- changed docs/adr/ADR-008-dependencies.md, docs/adr/ADR-023-install-and-ci.md, scripts/install-remote.sh (+4 / -90)

- over 2 pass(es), 2 iteration(s)
- DSSTEP-1: not needed: scripts/install-remote.sh is no longer in the tree; this round removed it with git rm, and a removal adds no line to quote (holds)
- DSSTEP-2: done — docs/adr/ADR-023-install-and-ci.md | - §1 → `tests/integration/install-copy-flow-test.sh`; `tests/integration/zbuild-version-subcommand-test.sh`; `tests/integration/zbuild-upgrade-subcommand-test.sh` (holds)
- DSSTEP-3: done — docs/adr/ADR-008-dependencies.md | - §2 → `tests/unit/run-tests-bash-floor-test.sh` SPEC-3; `tests/unit/required-software-test.sh` R1, R6 (holds)
