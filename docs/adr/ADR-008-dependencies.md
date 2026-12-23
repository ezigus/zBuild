# ADR-008 — Dependencies

**Status:** Live

## Decision

### §1 — GitHub Actions

Actions are pinned to their latest stable major (`@v6`), never a SHA or a minor. Dependabot (`.github/dependabot.yml`) opens weekly update PRs, merged by a person; it never scans the frozen legacy tree.

### §2 — Runtimes

zBuild's runtime is bash, 5.3 or later (the floor ADR-023 §3 sets); Node is needed only to install. CI runs the current Node LTS; `package.json` declares the minimum. A direct production dependency is avoided; one that is added is pinned to its minor, and `package-lock.json` is committed.

## Why

A stale action breaks CI on a deprecation nobody saw coming; a dependency nobody needs is one more thing to break.

## Enforced by

- §1 → `tests/unit/lint-action-versions-test.sh`; `tests/unit/dependabot-excludes-legacy-test.sh`
- §2 → `tests/unit/run-tests-bash-floor-test.sh` SPEC-3; `tests/unit/required-software-test.sh` R1, R6
