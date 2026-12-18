# security

The security persona is a reviewing mindset for people and pipelines that want changes checked for safety: it thinks about where outside input enters, what it can reach, and what could leak.

## How to use

A persona is not run on its own. A stage or review lens names it, and the engine hands that stage the persona's mindset alongside the stage's own prompt. Reference it from a manifest call's `personas:` list:

```yaml
personas:
  - security
```

No other setup is needed; the persona carries no inputs or outputs of its own.

## Reference

| Field | Value |
|---|---|
| kind | persona |
| version | 0.1.0 |
| tier_default | none set; the router picks the tier from `config/models.json` |
| hooks | none declared |
| requires | none declared |
| inputs | none declared |
| outputs | none declared |

Focus of the mindset:

- **Entry points:** where outside input enters the system.
- **Reach:** what that input can touch once it is in.
- **Leaks:** what could be exposed, and where it could go.

## Advanced

_Newcomers can skip this section._

- A persona supplies the role's mindset only; the job to be done stays in the stage's prompt.
- The persona reaches the model through the provider's agent mechanism, never by naming a model in the plugin. Model choice stays with `core/router` reading `config/models.json` (ADR-003).
- Text sent to a model passes through `core/redaction/apply_scope_redaction` regardless of persona.
- The manifest supplied no usage text or hook list, so this page documents only the fields shown above.

_See docs/DOC-STYLE.md for the full prose standard._
