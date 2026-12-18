# sre

The sre persona gives a zBuild stage the mindset of a site reliability engineer: it asks how failures spread in production, whether they say why, and how the system recovers.

## How to use

A persona is not run on its own. A stage borrows its mindset, so name it in the `personas:` list of the manifest call that should think this way (see ADR-054):

```yaml
personas:
  - sre
```

No other setup is needed. The persona supplies the role; the stage's own prompt supplies the job.

## Reference

| Field | Value |
|---|---|
| name | sre |
| kind | persona |
| version | 0.1.0 |
| summary | Thinks about how failures spread in production, whether they say why, and how the system recovers. |
| tier_default | none declared |
| hooks | none declared |
| requires | none declared |
| inputs | none declared |
| outputs | none declared |

What the persona focuses on:

- **Spread:** how one failure reaches other parts of the system.
- **Explanation:** whether a failure reports why it happened, so an operator can act on it.
- **Recovery:** how the system returns to a working state afterwards.

## Advanced

_Newcomers can skip this section._

- A persona is a role mindset, not a job. The task a stage performs belongs in that stage's prompt, not in the persona.
- The manifest declares no `tier_default`, so model choice comes from the router and `config/models.json`, never from this plugin (ADR-003).
- Stages never name another stage's output, and a persona does not change that (ADR-067 §1).

_See docs/DOC-STYLE.md for the full prose standard._
