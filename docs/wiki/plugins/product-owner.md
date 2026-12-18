# product-owner

The product-owner persona judges work by what the person who asked for it can do or see once it is done. It is for anyone running a zBuild pipeline who wants results measured against the requester's outcome rather than against implementation details.

## How to use

The manifest gives no usage example. A persona is not run on its own. A stage's manifest `personas:` entry names it, and the engine hands it to that stage's call as the role mindset. For example:

```yaml
personas:
  - product-owner
```

The prompt for the call still carries the job. The persona supplies only the viewpoint.

## Reference

| Field | Value |
|---|---|
| name | product-owner |
| kind | persona |
| version | 0.1.0 |
| summary | Measures work by what the person who asked can do or see once it is done. |
| tier_default | not set |
| hooks | not stated in the source data |
| requires | not stated in the source data |
| inputs | not stated in the source data |
| outputs | not stated in the source data |

## Advanced

_Newcomers can skip this section._

- A persona is a role mindset, not a job. Its job lives in the stage prompt.
- The source data for this page held no manifest body, so hooks, requires, inputs and outputs are not listed. Check `plugins/` for the plugin's `manifest.yaml` before relying on them.
- Model choice for a call goes through `core/router` reading `config/models.json`. The persona does not name a model (ADR-003).

_See docs/DOC-STYLE.md for the full prose standard._
