# developer

The developer persona is a role mindset for zBuild stages that write code, for anyone who wants that work to put correctness first. It helps keep code to what was decided, done in the simplest way, with a failure understood before it is acted on.

## How to use

A persona is not run on its own. A stage or a manifest call takes it on, and the provider hands it to the model as the role it plays while doing the stage's job. The job itself lives in the stage's prompt, not in the persona.

Attach it to a call in a manifest with the `personas:` field, using the plugin's id:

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
| hooks | none listed |
| requires | none listed |
| inputs | none listed |
| outputs | none listed |

What the persona stands for:

- **Correctness first**: the code does what was decided.
- **Simplest way**: it does so as simply as possible.
- **Failures understood before acted on**: find why something failed before changing anything.

## Advanced

_Newcomers can skip this section._

- A persona supplies the role's mindset only. The stage's job belongs in its prompt.
- Model choice is not made here. All model selection goes through `core/router` reading `config/models.json` (ADR-003), so a persona never names a model.
- All text bound for a model, including a persona's, passes through `core/redaction/apply_scope_redaction`.

_See docs/DOC-STYLE.md for the full prose standard._
