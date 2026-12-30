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

### §6 — File reads are fenced and checked

A stage's file reads (Read, Grep, Glob) stay inside the places the call may read (ADR-003 §4). What a read returns is held to the same secret check (`scripts/lib/secret-patterns.sh`): each value it detects is redacted before the model sees it. A result that cannot be checked is withheld: the model's turn ends on it, and no read is allowed when the check cannot be loaded. The run says which happened, redacted or withheld (`router.read.redacted`). A call whose read result was withheld fails, and a check that dies before it answers withholds the result. Once a read result of a call was redacted, the call cannot put the placeholder `<secret>` into any file but its notes file with Write or Edit, nor run a shell command that holds it: the real line is still in the file.

A record of redacted reads that is gone or cannot be written when the call ends counts as a withheld read, and a redaction the check cannot note withholds the result. The run still says what happened when the stage's time limit stops it, or a signal stops a run waiting on the stage, before the call returns; nothing is promised for a map's stages when a signal stops the run, for a process killed outright or for a full disk. The record is kept from the file tools, not from a call's shell, which is not fenced. No call has the CLI attach the files its prompt names with `@`.

## Why

A secret sent to a model is published. Making redaction part of the call means no stage can forget it.

## Enforced by

- §1 → `tests/unit/redaction-chokepoint-test.sh`; `tests/unit/persona-agent-delivery-test.sh` PA12, PA13; `tests/integration/router-precondition-parallel-test.sh`; `tests/integration/router-precondition-test.sh` OV1, OV2
- §2 → `tests/unit/private-paths-test.sh` P1, P2, P3, P5; `tests/e2e/redaction-edge-cases-test.sh`; `tests/unit/route-cli-redaction-test.sh` T1
- §3 → `tests/unit/private-paths-test.sh` P4; `tests/unit/router-permissions-deny-test.sh`
- §4 → `tests/unit/call-hook-test.sh` G1, G4
- §5 → `tests/unit/core-redaction-test.sh`
- §6 → `tests/unit/read-fence-test.sh`; `tests/unit/read-redact-test.sh` DSPLCW-1, DSPLCE-1, DSPLCB-1, DSWFLS-1, DSWFLL-1, DSDEAD-1; `tests/unit/read-record-test.sh` DSATCH-1, DSUNW-1, DSLOGD-1, DSGONE-1; `tests/unit/read-stopped-test.sh` DSKILL-1, DSSGNL-1
