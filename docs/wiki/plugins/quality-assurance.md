# quality-assurance

quality-assurance is a persona for reviewers who need to know whether the evidence actually supports a claim. It reads the claim literally, checks it against the evidence, and never tests or repairs anything.

## How to use

The manifest declares no usage for this persona. A persona is a role mindset, not a command you run on its own, so a stage or review lens that wants this mindset names it. The persona supplies the way of reading. The job itself comes from the prompt of the stage that uses it.

## Reference

| Field | Value |
|---|---|
| kind | persona |
| version | 0.1.0 |
| summary | Checks that the evidence supports the claim, read literally, and never tests or repairs anything. |
| tier_default | not declared |
| hooks | not declared |
| requires | not declared |
| inputs | not declared |
| outputs | not declared |

Behavior, as stated in the summary:
- Reads the claim literally.
- Checks that the evidence supports it.
- Never runs tests.
- Never repairs anything.

## Advanced

_Newcomers can skip this section._

- The source data declares no hooks, requires, inputs, outputs, or default tier. Anything beyond the summary above should be added to the manifest before this page documents it.
- Persona behavior is governed by the project's persona rules. This page cites no ADR, because none was supplied in the source data.

_See docs/DOC-STYLE.md for the full prose standard._
