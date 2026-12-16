# review-lens

The review-lens plugin is a single advisory review stage that runs one focused lens as an isolated LLM call and returns its findings.

**Review Lens (single, advisory)**

- **Kind:** `agent`
- **Stages:** `lens-security`, `lens-performance`, `lens-red-team`, `lens-correctness`, `lens-tests`, `lens-scope`, `lens-sre`, `lens-rules` (each a stage file in `config/stages/`, ADR-078)
- **Manifest:** `plugins/agent/review-lens/manifest.yaml`

## Manifest

```yaml
id: review-lens
name: Review Lens (single, advisory)
kind: agent
# ADR-040 §5: convergence marker. `advisory` = NEVER blocks convergence; must
# NOT appear on a must-pass / exit_when path.
convergence: advisory
version: 0.1.0
description: |
  A single advisory review lens as its OWN isolated LLM stage (ADR-040 §3,
  EPIC #1129 C1). One isolated, redacted route_to_model call asks ONE lens's
  question over evidence it is fed, then writes a normalized lens-<name>.json
  and its findings as records (#2679). Advisory only: it never recommends a merge
  action and never gates the pipeline — a failed or unparseable lens degrades
  to an empty result and the stage still returns 0.

  Parametrized per lens: the SAME plugin serves security / performance /
  red-team / correctness / scope etc. Each lens is a stage of its
  own (config/stages/lens-<lens>.yaml, ADR-078); the lens is its stage file's
  config.lens, and its files are named by the stage. Packaged
  as a member of the ADR-039 `aggregate: advisory` lens group; the
  review-aggregator merges the per-lens results (the C3 cutover). This evolves
  ADR-038's single-stage fan-out into composable lens stages while keeping its
  evidence-fed, isolated-call contract (ADR-038 §2).

hooks:
  run: review_lens_run
  cleanup: review_lens_cleanup

requires:
  core:
    - redaction
    - event-bus
    - state
    - router
  plugins: []

# Deliberately NO provides.artifact_type: this stage is advisory, so it opts
# out of the blocking contract-violated machinery (contracts.sh).
provides:
  schema_version: 1

config:
  tier_default: T2
  # The lens this stage is (its stage file's; ADR-078).
  lens: correctness

inputs:
  - id: scope_manifest
    type: file
    source: stage:intake
    required: true
  - id: diff_patch
    type: file
    path: "${artifact_dir}/diff.patch"
    source: stage:build
    required: true

outputs:
  - id: lens_result
    path: "${artifact_dir}/lens-correctness.json"
    type: review-lens.json
    required: true
    primary: true

state:
  persisted:
    - last_lens
  reconstructed: []
```

_See [[Pipeline-and-Stages]] for how this plugin is dispatched, and [[Writing-Plugins]] for the contract._
