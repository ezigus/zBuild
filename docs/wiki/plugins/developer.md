# developer

The developer persona is a role mindset for zBuild stages that write code: it cares first about correctness, meaning code that does what was decided, in the simplest way, with a failure understood before it is acted on.

## How to use

A persona is not run on its own. A stage or a manifest call takes it on, and the provider hands it to the model as the role it plays while doing the stage's job. The job itself lives in the stage's prompt, not in the persona.

Attach it to a call in a manifest with the `personas:` field (the name below is the plugin's id):

```yaml
personas:
  - developer
```

No CLI command invokes this plugin directly.

## Reference

| Field | Value |
|-------|-------|
| id | developer |
| kind | persona |
| version | 0.1.0 |
| tier_default | none declared |
| usage | none declared |

What the persona stands for:

- **Correctness first**: the code does what was decided, not what seemed close.
- **Simplest way**: the smallest change that guarantees the outcome.
- **Failures understood before acted on**: find why something failed before changing anything.

The source data lists no hooks, requires, inputs or outputs for this plugin.

## Advanced

_Newcomers can skip this section._

- A persona supplies the role's mindset only. The stage's job belongs in its prompt (see ADR on persona overhaul, landed 2026-11-15; confirm the ADR number in `docs/adr/` before citing it).
- Model choice is not made here. All model selection goes through `core/router` reading `config/models.json` (ADR-003), so a persona never names a model.
- Any text the persona produces for a model passes through `core/redaction/apply_scope_redaction`.

_See docs/DOC-STYLE.md for the full prose standard._
