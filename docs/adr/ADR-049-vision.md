# ADR-049 — The vision document

**Status:** Live

## Decision

### §1 — Where it is and what it holds

A repository's vision is `.zbuild/vision.md`, and nowhere else: a Markdown file, optional YAML frontmatter, conventionally `## Intent` and `## Principles`, at most 300 words of body. It reaches every stage as the intent in the engine's From the repo section (ADR-067 §2), through redaction.

### §2 — The admission gate

Before a run starts, the vision is checked (`scripts/lib/vision.sh`) in the mode `ZBUILD_VISION_GATE`, else `.zbuild/config.yaml` `vision.gate`, else `enforce`: `enforce` refuses a missing, malformed or too-long vision; `warn` says so and goes on; `off` skips the check. An unknown mode is `enforce`.

## Why

Every stage should judge the work against what the project is for, in the project's own words.

## Enforced by

- §1 → `tests/unit/vision-validator-test.sh`; `tests/unit/vision-init-test.sh`
- §2 → `tests/unit/vision-admission-gate-test.sh`; `tests/unit/vision-gate-config-test.sh`
