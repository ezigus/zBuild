# review-lens

review-lens runs one advisory code-review lens (for example security or operability) as its own isolated LLM stage, so a reviewer can add or remove lenses from a pipeline one at a time. It is for pipeline authors who want focused, independent second opinions on a change, each reported as findings the build can answer.

## How to use

Add one `review-lens` stage per lens to the template's `flow:`, and name the lens in the stage file's `config.lens`. Lens stages run as members of an `aggregate: advisory` parallel group.

```yaml
stages:
  security-lens:
    plugin: review-lens
    config:
      lens: security
```

Each stage makes one model call, judges the whole branch's change (from the commit the branch started from), and writes its findings as records under its own id prefix. When the stage fails is set by the template's `fail_on`, not by the lens.

A lens needs three things in place or it reviews nothing and says so in its result:

- `config.lens` naming a lens.
- An id prefix for that lens in its stage file.
- A job text at `plugins/agent/review-lens/lenses/<lens>.md`.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| hook | `review_lens_run(stage, state_file)` |
| tier_default | not set in the manifest; the tier is resolved per stage through the router (`resolve_tier`) |
| inputs | the change (merge-base diff and changed files), the SPECs from design's records, records addressed to the lens |
| outputs | `<stage>-output.json` (verdict first, then its records) and `<stage>-summary.md`, in the run's artifact directory |

Result outcomes written when the lens cannot review (each is a contract-3 result, and the stage exits 0 or 1):

| Outcome | Cause |
|---|---|
| `misconfigured` | no state file, no `config.lens`, no id prefix, no job text, prompt could not be composed, or no usable model tier |
| `broken` | a records file the lens is shown cannot be read |

Behavior:

- **One call per lens.** Each lens is a separate model call, not one prompt with several sections.
- **Redaction.** The assembled prompt goes through the router's redaction chokepoint.
- **Fresh composition.** The lens judges from scratch: no notes and no rule to confirm earlier work.
- **Records.** Its findings and any records meant for it are shown to it; each must be answered with a status.
- **Models are data.** Model choice comes from the router and `config/models.json`, never from the plugin.

## Advanced

_Newcomers can skip this section._

- **ADR-054:** the plugin contract, a contract-3 result on every exit path, exit 0 or 1.
- **ADR-003/017:** models as data and per-stage tier.
- **ADR-004:** the redaction chokepoint for all LLM-bound text.
- **ADR-027:** the JSON envelope.
- **ADR-067 §5, §7:** the one record-form call and take; the lens is pointed at the change and reads it with git.
- **ADR-068 §4:** records shown to a stage are each owed an answer.
- **ADR-069 §8:** the isolated-call discipline and lens taxonomy.
- **ADR-077:** findings are records under the lens's own prefix, in its own records file, and its check call is the validator that closes them.
- **ADR-021:** advisory aggregation of lens stages.
- **ADR-021 / #1581:** the prior-work seam seeds a lens from its earlier finding.
- **ADR-067 §1 / #2364:** the lens finds earlier work by content (`earlier-output.sh`), never by naming another stage's output.
- **Router tagging:** calls carry `ZBUILD_ROUTER_ARTIFACT_ID=review-lens`; an outer caller's tag is restored afterwards.
- **Signals:** an interrupt handler is installed around the call (`stage_signal_begin`).

_See docs/DOC-STYLE.md for the full prose standard._
