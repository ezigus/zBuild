# developer

The developer persona is a role mindset for people using zBuild to have a model work on code. It addresses the risk of code that drifts from what was decided, or of fixes made before a failure is understood, by putting correctness first.

## How to use

The developer plugin is a persona, so it describes how a role thinks rather than a job to run. Its manifest declares no usage text, so this page gives no command or config fragment to copy.

## Reference

| Field | Value |
|-------|-------|
| id | developer |
| kind | persona |
| version | 0.1.0 |
| summary | Cares first about correctness: code that does what was decided, in the simplest way, with a failure understood before it is acted on. |
| usage | none declared |
| tier_default | none declared |
| hooks, requires, inputs, outputs | none listed |

The persona stands for three things:

- **Correctness first:** the code does what was decided.
- **Simplicity:** the code does it in the simplest way.
- **Understanding failures:** a failure is understood before it is acted on.

## Advanced

_Newcomers can skip this section._

- Model choice is separate from the persona's mindset. All model selection goes through `core/router`, which reads `config/models.json` (ADR-003).
- All text bound for a model passes through `core/redaction/apply_scope_redaction`.

_See docs/DOC-STYLE.md for the full prose standard._
