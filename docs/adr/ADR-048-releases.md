# ADR-048 — Releases and versions

**Status:** Live

## Decision

### §1 — The default scheme is `A.B.C.D`

`A.B` is the last completed initiative (its release is `A.B.0.0`), `C` counts the releases cut since it, and `D` counts the issues closed since it. The `VERSION` file has no leading `v` (tags do) and accepts three or four parts.

### §2 — The scheme is a backend

Versioning is an ADR-011 backend (`initiative-count` by default); a repository may select another. The default strategy keeps a pure `compute_version` apart from the code that gathers its inputs from git and GitHub. An unknown backend fails loudly.

### §3 — Cutting a release

`zbuild --version` prints the stamped `VERSION` file, never a recomputed value. `scripts/release.sh` cuts a release; a major cut (`--major`) needs the milestone "Initiative <A+1>.0" to exist with no open issue, unless `--force`. A scheduled workflow cuts a patch every Monday and skips when no issue has closed. Distribution is the one install path (ADR-023).

## Why

A version should say how far the work has come, and a major release should mean an initiative is really done.

## Enforced by

- §1 → `tests/unit/compute-version-test.sh`
- §2 → `tests/unit/versioning-backend-test.sh`
- §3 → `tests/integration/release-sh-major-guardrails-test.sh`; `tests/integration/release-sh-scheduled-test.sh`; `tests/integration/release-yml-version-test.sh`
