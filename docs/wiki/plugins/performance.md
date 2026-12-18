# performance

The performance persona gives a zBuild stage a performance engineer's point of view, so it thinks about where time and resources go on the paths the program runs most.

## How to use

Name the persona in a stage's `personas:` entry in the template manifest; the engine delivers it to that stage's model call. It is not run on its own and has no CLI command.

```yaml
# template manifest fragment
personas:
  - performance
```

## Reference

| Field | Value |
|---|---|
| name | performance |
| kind | persona |
| version | 0.1.0 |
| tier_default | none declared |
| usage | none declared |

The manifest declares no hooks, requires, inputs or outputs in the source data provided.

## Advanced

_Newcomers can skip this section._

A persona sets a role's mindset only; the job itself lives in the stage's prompt. Model selection is not made here: it goes through `core/router` reading `config/models.json` (ADR-003), so the persona names no model and the manifest sets no default tier.

The source data supplied no manifest body, so the hooks, requires, inputs and outputs fields are left unlisted rather than guessed. See docs/DOC-STYLE.md for the prose standard.
