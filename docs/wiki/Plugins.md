# Plugins reference

A **plugin** is the code a stage runs. A stage — one job in a run, such as "write the tests" — names the plugin it runs in its stage file, so the same plugin can serve several stages: the eight review lenses all run `review-lens`. This page lists every plugin, with a page for each that says what it does and what it needs.

Each page is generated from the plugin's `manifest.yaml`. See [[Writing-Plugins]] to write your own.

## Plugins that stages run

| Plugin | Kind | Run by |
|---|---|---|
| [[plugins/hydrate]] | tool | hydrate |
| [[plugins/intake]] | agent | intake |
| [[plugins/design]] | agent | design |
| [[plugins/test-author]] | agent | test-author |
| [[plugins/build]] | agent | build |
| [[plugins/test]] | tool | test |
| [[plugins/issue-acceptance]] | agent | issue-acceptance |
| [[plugins/review-lens]] | agent | the eight `lens-*` stages |
| [[plugins/pr-delivery]] | tool | pr |
| [[plugins/teardown]] | tool | release, and `zbuild clean` |
| [[plugins/persist]] | tool | persist |

`agent` plugins make model calls, always through the engine's router; `tool` plugins run no model.

## Personas

A **persona** is the point of view a model call takes — an architect, a tester, a security reviewer. Each stage file names the persona for each of its calls. See [[plugins/personas]].

| Persona | | |
|---|---|---|
| [[plugins/architect]] | [[plugins/developer]] | [[plugins/performance]] |
| [[plugins/product-owner]] | [[plugins/quality-assurance]] | [[plugins/red-team]] |
| [[plugins/security]] | [[plugins/sre]] | [[plugins/test-strategist]] |

## Backends

Plugins the engine itself uses, chosen per machine or repository (ADR-011), not run as stages.

| Plugin | What it backs |
|---|---|
| [[plugins/claim-coordinator-github-labels]] | which machine works on an issue (ADR-005) |
| [[plugins/cache-local]], [[plugins/cache-gh-actions]] | the content cache |
| [[plugins/memory-sqlite]], [[plugins/memory-ruflo]] | the memory store |
| [[plugins/orch-bash-parallel]], [[plugins/orch-ruflo-hive]], [[plugins/orch-mock]] | running work in parallel |
