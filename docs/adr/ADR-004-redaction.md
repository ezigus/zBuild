# ADR-004 — Redaction: no model-bound text leaves unredacted

**Status:** Live

## Decision

### §1 — One chokepoint, owned by the router

`core/redaction/apply_scope_redaction` is the one function that prepares model-bound text. The router calls it on every prompt as part of the model call (`route_to_model`, `route_to_model_loop`), unless the stage already redacted it, so text cannot reach a model without it. No code outside `core/redaction/` and `core/router/` calls a model; a plugin that does is a bug.

### §2 — Only private paths are taken out

A private path — the engine's list in `config/private-paths.txt` (`.zbuild/secrets/`, `.git/`, `.env`, `*.pem`, `*.key`, SSH keys, cloud and package credentials), plus a template's `private_paths:` and the repository's `.zbuild/private-paths` — is replaced with `<private>` wherever it appears, code fences included. A template or repository can add to the list, never remove an engine default. Every other path is left as it is. No scope manifest is needed.

### §3 — Private files cannot be opened either

Every model call is denied reading and editing a private path, by deny rules the router merges into the call's permissions. A call that has a shell (it runs commands, or its git reads files) is given the list in its tool hook, and the hook refuses a command that names a private file, saying which: by its path from the repository root (`./`, `..` and the repository's own prefix aside), or by a wildcard that matches a name of the entry's form or a file in a private folder. The hook sees the command, not the files the command opens: a command that reads a whole folder (`grep -r`, a bare `*`), changes folder first, or builds a name as it runs, is not caught.

### §4 — No secret leaves in a web search

A call's tool hook refuses a web search query or fetched address that holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition), and tells the model why. A web search or fetch that names a private file is not refused.

### §5 — What it reports

Each redaction emits `redaction.applied` with `size_before` and `size_after` (bytes), `redactions` (the private paths taken out) and `cycle`. Running it twice gives the same output; an empty input leaves an empty output.

## Why

A secret sent to a model is published. Making redaction part of the call means no stage can forget it.

## Enforced by

- §1 → `tests/unit/redaction-chokepoint-test.sh`; `tests/integration/router-precondition-test.sh`
- §2 → `tests/unit/private-paths-test.sh` P1, P2, P3, P5; `tests/e2e/redaction-edge-cases-test.sh`; `tests/unit/route-cli-redaction-test.sh` T1
- §3 → `tests/unit/private-paths-test.sh` P4; `tests/unit/router-permissions-deny-test.sh`; `tests/unit/call-hook-test.sh` G10
- §4 → `tests/unit/call-hook-test.sh` G1, G4
- §5 → `tests/unit/core-redaction-test.sh`
