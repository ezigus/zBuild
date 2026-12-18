# architect

The architect persona is a role mindset for zBuild stages that think in boundaries and dependencies, preferring the smallest design that fits the system's own patterns. It is for maintainers who want design work to stay small and consistent with the existing code.

## How to use

A persona is not run on its own. A stage takes it on when the manifest names it for a call, through the `personas:` field. The persona sets the role's mindset; the job itself comes from the stage's prompt.

```yaml
# in a plugin manifest.yaml, for a call that should think like an architect
personas:
  design: architect
```

## Reference

| Field | Value |
|---|---|
| name | architect |
| kind | persona |
| version | 0.1.0 |
| summary | Thinks in boundaries and dependencies, and prefers the smallest design that fits the system's own patterns. |
| tier_default | none declared |
| hooks | none declared |
| requires | none declared |
| inputs | none declared |
| outputs | none declared |

## Advanced

_Newcomers can skip this section._

- A persona carries the role's mindset only. The job a stage performs is written in that stage's prompt, not in the persona.
- The engine delivers the persona to the model through the provider, and model choice stays with `core/router` reading `config/models.json` (ADR-003).
- All text bound for a model passes through `core/redaction/apply_scope_redaction`.

_See docs/DOC-STYLE.md for the full prose standard._
