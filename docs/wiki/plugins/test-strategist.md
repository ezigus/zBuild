# test-strategist

Test-strategist is a persona that looks for the ways code can be wrong, and trusts only a check that could fail. It is for anyone setting up a zBuild stage that needs a skeptical test-design mindset, not a cheerleader for passing tests.

## How to use

A persona is not run on its own. You attach it to a stage call, and the stage then works in this role. Name it in the `personas:` list of the call in your template manifest:

```yaml
personas: [test-strategist]
```

The persona sets the mindset only. The job itself (what to write, what to check) stays in the stage's prompt.

## Reference

| Field | Value |
|---|---|
| name | test-strategist |
| kind | persona |
| version | 0.1.0 |
| tier_default | none declared |
| usage | none declared |

The manifest source data supplied no hooks, requires, inputs or outputs, so none are listed here.

## Advanced

_Newcomers can skip this section._

- A persona carries a role mindset, not a job. The task belongs in the stage prompt, and the provider delivers the persona (ADR-054 covers stages and plugins).
- The manifest declares no `tier_default`. Model choice goes through `core/router` reading `config/models.json`, never a model name in the persona.
- A stage never names another stage's output. A persona attached to a stage finds what it needs in the earlier outputs the engine hands over (ADR-067 §1).

_See docs/DOC-STYLE.md for the full prose standard._
