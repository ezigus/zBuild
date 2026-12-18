# Plugins reference

In plain terms: a **plugin** is a small, replaceable piece that performs exactly one step — things like "run the tests", "post a review comment", or "scan for secrets". Each plugin has a declared contract (what it reads in, what it writes out), and the engine wires them together. You'd look here to understand what a specific step does, what inputs it needs, and what it produces.

One page per **leaf node** (plugin). Each is generated from its `manifest.yaml` — the embedded manifest on each page is the source of truth. See [[Writing-Plugins]] for the contract (ADR-054).

| Plugin | Kind | Role |
|---|---|---|
| [[plugins/build]] | agent | builder |
| [[plugins/design]] | agent | designer |
| [[plugins/intake]] | agent | intake |
| [[plugins/pr-delivery]] | tool | pr |
| [[plugins/review-lens]] | agent | review_lens |
| [[plugins/spec-acceptance]] | agent | acceptance_gate |
| [[plugins/personas]] | persona | — |
| [[plugins/claim-coordinator-github-labels]] | claim-coordinator | claim-coordinator |
| [[plugins/cache-gh-actions]] | tool | cache-backend |
| [[plugins/cache-local]] | tool | cache-backend |
| [[plugins/design-gate]] | tool | design_gate |
| [[plugins/memory-ruflo]] | tool | memory-backend |
| [[plugins/memory-sqlite]] | tool | memory-backend |
| [[plugins/orch-bash-parallel]] | tool | orchestrator-backend |
| [[plugins/orch-mock]] | tool | orchestrator-backend |
| [[plugins/orch-ruflo-hive]] | tool | orchestrator-backend |
| [[plugins/secret-scan]] | tool | secret_scan |
| [[plugins/shape-floor]] | tool | shape_floor |
| [[plugins/test]] | tool | tester |
