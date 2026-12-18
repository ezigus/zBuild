# Configuration

zBuild is set up through a few data files: which AI model to use for each kind of work, which template a run follows, and settings a repository keeps for itself in its own `.zbuild/` folder. This page explains each one, and what changing it does. No prior zBuild experience needed.

---

## Models and tiers

zBuild never asks for a model by name. Each model call asks for a **tier** — T0 to T4, from "no model at all" to "the most capable" — and `config/models.json` says which model serves each tier. Model names change often; tiers do not, so you change models by editing that one file, never code.

Each tier lists its candidates: the provider, the model family, its context window, whether its prompts can be cached, and a weight for choosing between candidates. T0 means no language model.

A stage file names the tier for each of its model calls. A template can change a stage's limits: `timeout_s` for the whole stage, `router.timeout_s` and `router.max_turns` for each call, and `retry:` — how many more tries the engine gives a stage that broke, or finished with something still waiting on it (1 when unset). See [[mechanics/router-models-as-data]].

---

## Templates

A **template** says which stages a run has, in what order, and in which loops. It is a data file in `config/templates/`, so changing the shape of a run never means changing the engine. A template names stages, never plugins; each stage's own file, `config/stages/<stage>.yaml`, says which plugin it runs.

**Shipped templates:**

- **`simple`** (the default) — builds the change for one issue: `hydrate → delivery_loop (intake, build_test_cycle (design, test-author, build, test, issue-acceptance), the eight review lenses) → pr`, then `release` and `persist` on every exit. See [[Pipeline-and-Stages]].
- **`deliver`** — carries out, in CI, what a building run decided at its end: merge the change, or open its pull request.

A template also sets the run's `merge_policy`: `auto` merges when every loop passed, `auto_unless_flagged` (the default) merges only when nothing the pr stage requires failed, and `manual` never merges. A template that still sets a retired key — a stage's `gate:`, a loop's `feedback:`, a top-level `cycles:` — is refused when it loads.

---

## Per-repository settings (`.zbuild/`)

A repository keeps its own settings in a `.zbuild/` folder at its root. They apply to that repository only.

| Path | What it does |
|---|---|
| `.zbuild/vision.md` | The repository's vision, given to every stage (ADR-049). `zbuild vision init` writes one. |
| `.zbuild/rules.md` | The repository's rules, given to every stage whole (see below). |
| `.zbuild/prompts/<stage>-overrides.md` | Extra guidance for one stage (ADR-067). |
| `.zbuild/templates/<id>.yaml` | A template of your own in place of a shipped one. It names the template it `extends:`, and what it declares replaces the shipped template's whole, with no deep merge: copy the template and change it, rather than writing only the keys you want different (ADR-027). |
| `.zbuild/test-paths.txt` | The folders that hold the repository's tests (ADR-069). |
| `.zbuild/branch` | The name of the run's branch; `{key}` is the issue (`issue-<n>`). |
| `.zbuild/config.yaml` | Backend choices, such as `backends.versioning` (ADR-011). |
| `.zbuild/platforms.json` | Platform overrides and detection (ADR-011). Backends are chosen by `ZBUILD_<CAPABILITY>_BACKEND` or `.zbuild/config.yaml` `backends:`. |

### Repository rules (`.zbuild/rules.md`)

Some of zBuild's stages are AI agents that write files into your repository — test-author, for example, writes your acceptance tests. They write better code when they know your house rules: which lint rules you enforce, which patterns you ban, how your tests are laid out. Put those rules in one Markdown file and every such stage is given them:

```markdown
<!-- .zbuild/rules.md — notes in comments like this one are not sent -->
- Python 3.12, formatted with black; every file must pass `ruff check`.
- Tests live next to the code as `test_<module>.py` and use pytest fixtures, never unittest.
- Never call the network from a test; use the `fake_http` fixture.
```

zbuild reads it from `.zbuild/rules.md`, beside `.zbuild/vision.md`, and every stage's prompt holds its whole text, naming the file it came from. If your repository has no `.zbuild/rules.md`, an empty one, or one that is a link (zbuild does not follow it: keep the file itself there), the run's status comment says so, and every stage gets zBuild's short default rule set instead (follow the repository's existing style and contributor docs, pass its own linters and tests, never write secrets). Your file replaces the defaults rather than adding to them, so copy any default you want to keep.

Every stage gets the rules, from the engine, as part of its From the repo block (ADR-067 §2).

**Advanced (newcomers can skip).** The file is read through the same safety checks as the per-stage overrides (no symlinks or hardlinks out of `.zbuild/prompts/`, a 32 KiB cap), and the whole prompt passes the redaction chokepoint. Per-stage guidance (`.zbuild/prompts/<stage>-overrides.md`) reaches any stage it names the same way. See ADR-067 and its 2026-10-12 amendment.

---

## Environment variables

These are the most commonly needed environment variables. Set them in your shell or CI environment before running `zbuild`.

| Variable | Default | Purpose |
|---|---|---|
| `ZBUILD_HOME` | `~/.local/share/zbuild` | Where `install.sh` installs zBuild |
| `ZBUILD_STATE_ROOT` | `~/.zbuild/state` | Where zBuild keeps its state; runs for an issue live under `~/.zbuild/repos/<owner>/<repo>/issues/<issue>/runs/` |
| `ZBUILD_INSTALL_DIR` | `~/.local/bin` | Where CLI shims are installed |
| `ZBUILD_MCP_SERVERS` | — | MCP server URLs (newline-delimited); set by `--mcp-server` flags |
| `ZBUILD_MCP_TRANSPORT` | — | MCP transport (`stdio` or `sse`); set by `--mcp-transport` |
| `ZBUILD_MCP_TIMEOUT` | — | MCP timeout in seconds; set by `--mcp-timeout` |
| `ZBUILD_CLAIM_BACKEND` | — | Claim-coordinator backend (e.g. `local-fs` for test/CI) |
| `ZBUILD_CLAIM_STORE` | — | Claim store path (used with `ZBUILD_CLAIM_BACKEND`) |

The `--mcp-*` flags on `pipeline start` export these variables automatically; you only need to set them manually for advanced workflows. See [[CLI-Reference]] for the flags that set these.
