# ADR-004 — Redaction: no model-bound text leaves unredacted

**Status:** Live

## Decision

### §1 — One chokepoint, owned by the router

`core/redaction/apply_scope_redaction` is the one function that prepares model-bound text. The router calls it on every prompt and every persona it sends, every call, as part of the model call (`route_to_model`, `route_to_model_loop`) — whatever was redacted before — so text cannot reach a model without it, but for the operator's bypass below. No code outside `core/redaction/` and `core/router/` calls a model; a plugin that does is a bug. With no run id the router refuses: redaction cannot be scoped or reported. The one exception is an operator's audited bypass: `ZBUILD_SCOPE_OVERRIDE=1` together with `~/.zbuild/scope-override-token` holding the run's id (`bootstrap` when there is none) lets a call through unredacted; either alone is refused.

### §2 — Only private paths are taken out

A private path — the engine's list in `config/private-paths.txt` (`.zbuild/secrets/`, `.git/`, `.env`, `*.pem`, `*.key`, SSH keys, cloud and package credentials), plus a template's `private_paths:` and the repository's `.zbuild/private-paths` — is replaced with `<private>` wherever it appears, code fences included. A template or repository can add to the list, never remove an engine default. Every other path is left as it is. No scope manifest is needed.

### §3 — Private files cannot be opened either

Every model call is denied reading and editing a private path, by deny rules the router merges into the call's permissions. The same rules reach the model's shell in part: a Bash `cat` of a file under a denied folder is refused (measured on CLI 2.1.296, `core/router/permissions.sh` P10). Other ways a shell can read a file (another program, a link, a name built as it runs) are not measured, and nothing here claims to refuse them.

### §4 — No secret leaves in a web search

A call's tool hook refuses a web search query or fetched address that holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition), and tells the model why. Naming a private file is not refused.

### §5 — What it reports

Each redaction emits `redaction.applied` with `size_before` and `size_after` (bytes), `redactions` (the private paths taken out) and `cycle`. Running it twice gives the same output; an empty input leaves an empty output.

### §6 — Kept program output is masked when it is written

Program output the run keeps in its artifacts — the test stage's output log, the negative-control and reachability logs of the tests run against the code, and the stderr of a model call that failed (`stage-io/*.raw-claude-stderr.txt`) — is written by one writer, `zb_keep_output` (`scripts/lib/secret-patterns.sh`), which masks text that looks like a secret with the same patterns before it is written (a credential assignment whose value is quoted, or unquoted and random, as the industry's scanners judge one: hex or digits alone, or its entropy at least 3.5 bits a byte over its first 128 bytes, less for a value too short to reach that, and not all of it a name path, a call or a subscript, as `token = response.json_value` and `password = getPassword()` are, lines of code reading a value; an unquoted value ends at a space, `;` or `&`, so it never runs into the next assignment; the drawing of records judges a value by the same rule): byte by byte, so a byte that is no text in the locale hides nothing after it; a private key from its first line through its last, or to the end when it has none; the rest in one pass, a window at a time, each window ending only at a newline, which no pattern crosses; a NUL byte left out, never what follows it. The whole output is masked before any cut; output with a cap is then cut to it at a line's start, so the cut never splits a secret. Output nothing keeps is not written. The scan before a push stays as the backstop (ADR-021 §7).

## Why

A secret sent to a model is published. Making redaction part of the call means no stage can forget it.

## Enforced by

- §1 → `tests/unit/redaction-chokepoint-test.sh`; `tests/unit/persona-agent-delivery-test.sh` PA12, PA13; `tests/integration/router-precondition-parallel-test.sh`; `tests/integration/router-precondition-test.sh` OV1, OV2
- §2 → `tests/unit/private-paths-test.sh` P1, P2, P3, P5; `tests/e2e/redaction-edge-cases-test.sh`; `tests/unit/route-cli-redaction-test.sh` T1
- §3 → `tests/unit/private-paths-test.sh` P4; `tests/unit/router-permissions-deny-test.sh`
- §4 → `tests/unit/call-hook-test.sh` G1, G4
- §5 → `tests/unit/core-redaction-test.sh`
- §6 → `tests/unit/secret-left-out-test.sh` SL1; `tests/unit/secret-entropy-test.sh` EN1, EN2, EN3, EN4; `tests/unit/build-secret-scan-test.sh` C27; `tests/unit/kept-output-masked-test.sh` KO1, KO2, KO3, KO4, KO5, KO6, KO7, KO8, KO9, KO10, KO11; `tests/integration/router-sync-preserves-error-artifacts-test.sh` T10b; `tests/integration/router-loop-preserves-error-artifacts-test.sh` T9b
