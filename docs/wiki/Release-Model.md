# Release Model

zBuild is a command-line tool that takes a GitHub issue and builds the change it asks for. This page explains how zBuild's own releases are numbered and cut — what the four numbers in a version mean, how they are worked out, and how a repository can use a different scheme.

---

## What the version number means

zBuild versions look like `1.0.2.13` — four numbers separated by dots. Here's what each part means in plain terms:

| Part | Plain meaning | Technical detail |
|---|---|---|
| **`A.B`** (first two) | Which major milestone ("initiative") the release belongs to. Increments when a new initiative ships; resets C and D. | Anchored by the latest `vA.B.0.0` tag. Currently **`1.2`**. |
| **`C`** (third) | How many releases have been cut since the current milestone started. | Count of release tags under this `A.B`. |
| **`D`** (fourth) | How many GitHub issues have been closed since the current milestone started — a progress indicator. | Issues closed since the anchor tag. |

**Worked example:** `1.0.0.0` → `1.0.1.12` → `1.0.2.13` → … → `1.1.0.0` (when the next initiative, 1.1, ships).

The version is **never set by hand**. It's computed automatically from git tags and closed issues each time. The `VERSION` file holds no leading `v` — that prefix appears only on tags.

---

## Releases so far

`v1.0.0`, `v1.1.0.0` and `v1.2.0.0`. See [`CHANGELOG.md`](https://github.com/ezigus/zBuild/blob/main/CHANGELOG.md) and [Releases](https://github.com/ezigus/zBuild/releases) for what each holds.

---

## How a release is cut

`zbuild release` works out the version, writes the release notes and `CHANGELOG.md`, stamps `VERSION`, tags it and publishes the GitHub release, through one flow: a branch, a pull request, then the release. With no cadence flag it cuts a `--minor` release.

A scheduled workflow, `.github/workflows/zbuild-release-scheduled.yml`, starts that same flow **every Monday at 09:00 UTC**; edit the cron expression's fifth field to change the day. It skips the release only when nothing has merged and no issue has closed since the last one.

---

## Major release guardrail

Cutting a major release (`zbuild release --major`) advances the initiative from `A.B` to `(A+1).0`. Because this declares an initiative complete, zBuild enforces a pre-flight check before the release proceeds (even under `--dry-run`):

1. **Milestone must exist.** A GitHub milestone titled `"Initiative (A+1).0"` must be present. If none is found, the release fails with a clear error.
2. **No open issues.** The milestone's open issue count must be zero. If any issues remain open, the release fails and lists the count.

Both checks run before any file is mutated (CHANGELOG, VERSION, tarball). `--force` bypasses the check for testing or emergency cuts. `--minor` and `--patch` are unaffected.

**To cut a major release:** create a GitHub milestone titled `"Initiative <next>.0"`, close all issues under it, then run `zbuild release --major`.

---

## Advanced: pluggable versioning (newcomers can skip)

The `A.B.C.D` scheme above is the **default**, not the only option. zBuild's versioning is fully pluggable — you can replace it with any scheme (plain SemVer, calendar versioning, build numbers, `git describe`, etc.) without touching engine code.

Versioning is an [ADR-011](https://github.com/ezigus/zBuild/blob/main/docs/adr/ADR-011-backends-and-platforms.md) backend capability, selectable the same way as the `memory`, `orchestrator`, and `cache` backends:

- **Default backend:** `initiative-count` (the `A.B.C.D` scheme above)
- **Custom backend:** ship a `versioning-backend` plugin and select it via:
  - `ZBUILD_VERSIONING_BACKEND` environment variable, or
  - `backends.versioning` in `.zbuild/config.yaml`
  - Precedence: env > config file > compiled-in default

The engine calls `resolve_repo_version`, which dispatches to whichever strategy is selected. No scheme is hardcoded in core. See [ADR-048](https://github.com/ezigus/zBuild/blob/main/docs/adr/ADR-048-releases.md) for the full specification.

## Advanced: version file details (newcomers can skip)

- The version lives in `VERSION` at the repo root, copied to `$ZBUILD_HOME/config/VERSION` on install.
- `zbuild --version` reads `config/VERSION` first (before the repo-root `VERSION`) and validates the shape.
- A separate `$ZBUILD_HOME/version` file records per-install metadata (sha, branch, timestamp) — this is not the version.
- On case-insensitive filesystems (macOS), `VERSION` and `version` collide; the shape-guard rejects the metadata file and reads the true version correctly.
- Both 3-part (`1.0.0`) and 4-part (`1.0.0.0`) values are accepted during the transition period (`^[0-9]+(\.[0-9]+){2,3}$`).
- Model tiers T0–T4 are stable ordinals independent of the release version (see [[mechanics/router-models-as-data]]).
