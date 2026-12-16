# ADR-009: Platform-Aware Modularity

**Status:** Accepted; amended 2026-12-13 (ADR-078: stage files; roles gone; a map lists stages).
**Date:** 2026-05-24

## Context

zBuild's pipelines must adapt to multiple project types — iOS, Node, React, Python, generic — without templates fragmenting per platform and without forcing every plugin to know every platform. The original plan (ADR-001 plugin contract) handled "one plugin = one capability"; that worked for a single-platform world but breaks down for monorepos with both `ios/` and `api/` folders, or when a generic `coder` plugin should defer to a `coder-ios` if one exists.

Three things must work together:

1. **Modularity** — adding a new platform should require zero core code changes. Drop in a manifest, get detection + routing.
2. **Auto-detection** — repo content (Package.swift, package.json, etc.) drives platform selection; manual config overrides where needed.
3. **Fallback chains** — a platform-specialized plugin wins over a generic one; if no specialized version exists, the generic runs (or a clear failure if neither).

A v4 shipwright design (referenced in `~/.claude/plans/i-am-about-to-rustling-book.md`) explored a `role` abstraction parallel to plugins, sectioned prompts per stage, and three orchestration strategies (fanout/composite/sequential). We borrow concepts but adapt the implementation to zBuild's existing plugin contract instead of introducing a parallel "role" layer.

## Decision

Four mechanisms, layered atop the existing plugin contract:

### 1. Manifest fields for platform identity + role

Extend ADR-001's plugin manifest with three optional fields:

```yaml
# plugins/agent/security-lens-ios/manifest.yaml
id: security-lens-ios
name: iOS Security Audit Lens
kind: agent
version: 0.1.0
platform: ios                     # NEW: omit or null = generic fallback

provides:
  artifact_type: findings.json
  role: security-auditor           # NEW: semantic capability templates reference

platform_overrides:                # NEW: per-platform config without forking
  ios:
    max_findings: 25
    tier_default: T2

detect:                            # NEW: declarative detection signals
  signals:
    files:
      - pattern: "Package.swift"
        strength: high
      - pattern: "Podfile"
        strength: medium
    directories:
      - pattern: "ios/"
        strength: high
```

All three are **optional**:
- Plugins without `platform` default to `null` (generic / always-applicable).
- Plugins without `provides.role` are addressed by `id` only (templates can still name them directly).
- Plugins without `detect.signals` aren't part of platform detection (e.g., the generic redaction chokepoint).

### 2. Templates declare roles, not plugin IDs

Templates list semantic roles per stage; the runner resolves to a concrete plugin at dispatch time.

```yaml
# config/templates/standard.yaml
id: standard
name: Standard Pipeline
extends: null                      # Set to another template to inherit + override
defaults:
  strategy: fanout                 # Multi-platform stage behavior

stages:
  - id: intake
    gate: auto
    roles: [intake]
  - id: build
    gate: auto
    roles: [coder]
    strategy: fanout               # Override default per-stage
  - id: test
    gate: auto
    roles: [tester]
  - id: review
    gate: approve
    roles: [reviewer]
  - id: pr
    gate: approve
    roles: [vcs-coordinator]
```

The runner reads `state/platforms.json` (written by the detection subsystem), and for each `role` in a stage, resolves the matching plugin via the fallback chain.

### 3. Resolver: `(role, platform) → plugin` with fallback chain

```bash
resolve_plugin_for_role role platform
  → search plugins where provides.role == role AND platform == <platform>
  → if found: return it
  → else: search plugins where provides.role == role AND platform == null
  → if found: return it (generic fallback)
  → else: emit registry.role-unresolved event; pipeline decides (skip / fail)
```

Tie-breaking when multiple plugins claim the same `(role, platform)`: highest `version` wins; ties resolved alphabetically by `id` with a warning.

### 4. Three multi-platform strategies per stage

When `state/platforms.json` has more than one platform, the stage's `strategy` field decides:

- **`fanout` (default)** — run the role once per detected platform in parallel. Each invocation gets `ZBUILD_PLATFORM=<p>`. Artifacts aggregated by stage end.
- **`composite`** — run the role ONCE with all platforms' context bundled (e.g., a design doc spanning multiple platforms must be coherent).
- **`sequential`** — fanout serialized; halt on first failure if `per_platform_halt_on_fail: true`.

Strategy is template-overridable per stage; default is `fanout`.

### Auto-detection lives in core/, signals in manifests

`core/detect/platforms.sh` is an engine subsystem (not a plugin), invoked before any stage runs. It:

1. Reads `.zbuild/platforms.json` for manual overrides + disabled folders.
2. Globs `plugins/*/*/manifest.yaml`, extracts `detect.signals` from each.
3. Walks the repo, applies signals folder-by-folder.
4. Writes `state/platforms.json` for the runner + downstream plugins to consume.

Conflict resolution: rank by `strength` (high > medium > low); ties → emit `detection.conflict` event + use config override if present, else warn.

Fallback for unknown platforms: warn + skip the folder unless `.zbuild/platforms.json` sets `fallback_platform: <p>`.

### CLI surface

```
zbuild detect platforms [--explain] [--repo <root>]
zbuild pipeline start --platform-override <p>   # force whole-repo single platform
zbuild pipeline start --scope <path>            # restrict run to subset of folders
zbuild pipeline start --strategy <fanout|composite|sequential>   # deferred to wishlist
```

`detect platforms --explain` prints the per-folder resolution decision with the matching signals + source (config / detected / fallback). Critical for debugging "why did this folder get classified as ios?"

### Per-platform cost ceilings (extends ADR-003)

Cost ledger (#28, db-2) tracks per-(stage, platform) spend. `.zbuild/platforms.json` may set per-platform overrides:

```json
{
  "cost_overrides": {
    "ios":  { "max_tokens_per_stage": 200000 },
    "node": { "max_tokens_per_stage": 100000 }
  }
}
```

Ceiling enforcement is per-platform; one platform hitting cap doesn't downgrade others.

## Consequences

**Good:**
- Adding a new platform = drop a manifest with `detect.signals` + optionally specialized plugins. Zero core code changes.
- One `standard.yaml` template works for every platform; monorepos handled by `fanout` strategy.
- Generic plugins keep working as-is (the new fields are all optional).
- Detection is debuggable (`--explain`) and overridable (config + CLI flag).
- Cost ceilings per platform prevent one platform's budget blowout from affecting others.
- Fallback chain (`platform` → `null`) means a partial platform pack still works.

**Bad:**
- ADR-001 manifest schema grows (three optional fields). Manageable; backward-compatible.
- Resolver adds runtime indirection (role → plugin). Logged in events for observability.
- Template schema becomes YAML (legacy is JSON); migration is mechanical.
- Composite strategy is harder to reason about than fanout; default fanout is safer.
- Multi-platform detection requires walking the repo (small cost per pipeline start).

**Open questions deferred:**
- Glob patterns in `.zbuild/platforms.json` paths (literal-prefix only in v1).
- Per-pipeline-run strategy override via CLI (`--strategy` flag wishlist).
- Content-pattern detection signals (file content parsing) deferred to Phase 1+.

## Implementation Notes (Phase 0.5 — issue #208)

### ZBUILD_PLATFORM env contract

When the runner dispatches a stage using `fanout` or `sequential` strategy, each plugin invocation receives the env var **`ZBUILD_PLATFORM=<platform>`** set to the platform string for that invocation (e.g., `ios`, `node`, `generic`). Plugin authors should read this to adapt behavior per-platform.

`ZBUILD_PLATFORMS` (CSV) is reserved for `composite` strategy (Phase 1) and not yet set.

### Phase 0.5 deferred items

The following parts of this ADR are deferred to Phase 1:

- **`detect.signals` in manifests** — v1 detection uses hardcoded per-platform indicator patterns in `core/detect/platforms.sh`. Manifest signal parsing (list-of-maps YAML) is deferred.
- **`composite` strategy** — runner exits with an error if a template requests it.
- **`zbuild detect platforms --explain`** — CLI deferred.
- **Content-pattern detection signals** — deferred.

### Detection cache

`state/platforms.json` includes `repo_head_sha` (from `git rev-parse HEAD`). If the file exists and the SHA matches the current HEAD, `detect_platforms` returns the cached result without re-walking the repo. Cache is invalidated on commit.

### Backward-compatibility

The runner falls back to `_find_plugin_for_stage` (direct stage-ID match) in two cases:

1. **Template stage has no roles** — `template_stage_roles` returns empty (e.g., stage loaded from the built-in fallback list instead of a template).
2. **No plugin declares `provides.role`** — template stage lists roles but none of the installed plugins have a matching `provides.role` field; the resolver finds no candidates across all platforms. The runner then tries the direct ID match as a migration aid.

This lets existing plugins (without `provides.role`) continue working while new plugins adopt role-based manifests incrementally.

## Probe-Based Tool Selection (amended 2026-11-14, Issue #1700)

Host tool-form decisions — which `sed -i` form to use and which `stat` form to use
— come from a probe of the tool itself, run once when the library file loads,
never from a platform name. `$ZBUILD_PLATFORM` conveys which project platform the
engine is processing; it is not a reliable indicator of the host OS tools.

Concretely:
- `scripts/lib/compat.sh` probes `sed --version` at load time and stores the result
  in `_ZB_SED_INPLACE_ARGS`; `zbuild_sed_inplace` uses that variable.
- `scripts/lib/helpers.sh` probes `stat -c '%a'` (GNU form first, per RQPRO-3) at
  load time, taking a form only when it answers a mode, and stores the result in
  `_ZB_STAT_MODE_CMD`; `_zb_target_mode_v` uses
  that variable and calls `stat` exactly once per invocation.

### Enforced by

- `tests/unit/platform-probe-test.sh` — DSPRB-1: `zbuild_sed_inplace` works with
  `ZBUILD_PLATFORM` set to either wrong name; DSPRB-2: `_zb_target_mode_v` returns
  the file's own mode with `ZBUILD_PLATFORM` set to either wrong name; DSPRB-3: the
  stat probe tries the GNU `-c` form first; DSPRB-4: `_zb_target_mode_v` runs
  exactly one `stat` per call; DSPRB-5: the sed probe variable is set at load time;
  DSPRB-6: a form is taken only when it answers a mode; DSDEL-1: `zbuild_stat_size`
  is not defined after sourcing `scripts/lib/compat.sh`.
- `tests/unit/atomic-write-cost-test.sh` — W1 (DSBUD-1): `atomic_write` replacing a
  file starts one `stat`.
- `tests/e2e/fork-budget-test.sh` — the ADR-065 process budget still holds with the
  probes in place.

## ZBUILD_PLATFORM Contract (amended 2026-11-21, Issue #2532)

`ZBUILD_PLATFORM` is the target platform a work unit builds for. It says
nothing about the host OS.

Four statements govern its use:

- **§C1** — `ZBUILD_PLATFORM` is the target platform a work unit builds for;
  it carries a value such as `ios`, `node`, or `generic` and must never be
  equated with a host OS name.
- **§C2** — Every strategy that runs a work unit per platform (fanout, map over
  `platforms`) sets `ZBUILD_PLATFORM` to that platform before invoking the
  plugin. All other work units receive `ZBUILD_PLATFORM=generic`.
- **§C3** — Sourcing the shared libraries (`scripts/lib/helpers.sh`,
  `scripts/lib/compat.sh`, or any file they source) never changes
  `ZBUILD_PLATFORM`. A value set by the dispatcher is preserved.
- **§C4** — Nothing in `core/`, `plugins/`, or `scripts/` reads
  `ZBUILD_PLATFORM` to make a host-OS decision.

### Enforced by

- `tests/integration/strategy-platform-env-test.sh` — §C1: asserts the work
  unit baked by `_strategy_make_work_unit` exports `ZBUILD_PLATFORM=ios` and
  `ZBUILD_PLATFORM=node` (target platform values, never host OS names); §C2:
  asserts that the work unit baked for a platform exports that platform;
  `tests/unit/map-strategy-test.sh` SPEC-5 that map over `platforms` passes the
  element as the platform and any other dimension keeps `generic`; and
  `tests/integration/map-review-lenses-dispatch-test.sh` SPEC-5, which reads the baked
  `export ZBUILD_PLATFORM=` of a lens work unit, that it is `generic`;
  §C3 (DSPLAT-1): asserts that `ZBUILD_PLATFORM=ios` survives sourcing
  `scripts/lib/helpers.sh` in a fresh subprocess.
- `tests/unit/zbuild-platform-host-guard-test.sh` — §C4: scans every bash
  file under `core/`, `plugins/`, and `scripts/` (a `.sh` name, or a bash or sh
  first line, as `scripts/zbuild`), comments set aside, and fails on
  `ZBUILD_PLATFORM` assigned or compared to a host OS name (`macos`, `linux`,
  `darwin`, `unknown`, in any case), a `case` on it with a host-name label, or
  the same through a variable copied from it on an earlier line. A host name
  in other text (a log message) is not a comparison. One scan function serves
  every check. A value passed through a function argument or another file is
  not followed: the scan reads each file on its own.

## References

- [ADR-001 — Plugin Contract](ADR-001-plugin-contract.md) — manifest schema (extended here)
- [ADR-003 — Models as Data](ADR-003-models-as-data.md) — cost tier model (extended for per-platform ceilings)
- [ADR-006 — Resume Contract](ADR-006-resume-contract.md) — `state/platforms.json` is persisted state
- v4 shipwright design at `~/.claude/plans/i-am-about-to-rustling-book.md` — input but not adopted; v4 had a parallel `role` concept which zBuild absorbed into `provides.role` field instead.

## Amendment 2026-12-13 (ADR-078: stage files)

§2 and §3 no longer hold for stages: a template names stages, not roles, and a stage's plugin is the one its stage file's `runs:` names (`resolve_plugin_for_role` is gone). A stage of more than one platform runs that plugin once per platform. `provides.role` remains only on backends (a cache, a memory store, an orchestrator, a claim coordinator). Enforced by `tests/unit/stage-files-test.sh` SF2, SF6; `tests/integration/core-pipeline-runner-test.sh` (fanout 2 platforms; partial fanout).
