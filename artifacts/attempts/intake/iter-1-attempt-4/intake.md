a stage's file reads stay inside the repository; what a read returns is held to the secret check

## Decision

A stage's file reads (`Read`, `Grep`, `Glob`) stay inside the places it may read:

- the repository under work;

- the old copy of the code, for any call of a run that has one;

- the test folders it is given;

- the call's own notes file and its stage scratch (`ZBUILD_STAGE_SCRATCH`), which the engine tells it to read and write.

The tool hook refuses a read of any other path and tells the model why, as it already does for a secret in a web search. What a read returns is held to the same secret check as text sent off the machine.

## What is wrong today

- **Reads are unfenced.** `core/router/tool-hook.sh` lets a `Read` of any path outside the repository through. Its `Read|Grep|Glob` branch acts only when a code copy or a secret folder is set. Within it, the repository-path test exits early for any path that is not under the repository.

- **Probed on #2650 (review rounds 1 and 2, security and red-team lenses).** Given the flags a lens call gets, the hook allowed `Read /etc/hosts`, `Read ~/.ssh/id_rsa` and `Read ~/.config/gh/hosts.yml`. Only the token folder and a relative `../../../x` were refused.

- **Unredacted.** What a read returns goes to the model as a tool result. It does not pass through `core/redaction/apply_scope_redaction` as prompt text does (ADR-004).

- **Any stage can be steered to it.** A target repository's `.zbuild/rules.md` or issue text that names an outside path can lead any stage to read it. #2650's rules lens is told to open the specs the rules name, and its charter now says "a file of this repository, never one outside this repository", but only the hook can hold that.

## ADR

- **Amend ADR-004** (redaction chokepoint): a stage's file reads stay inside its places, and a read's result is held to the secret check.

- **Amend ADR-003 §4** (the call's hook guards what the words let through): `read-files` reads only the call's places: the repository, the old copy, the given test folders, its notes file and its stage scratch.

## Required behavior

Write each as a test first and watch it fail. The hook is our own code and runs for real; the model is not called.

- **R1.** A `Read`, `Grep` or `Glob` of a path outside the call's places is refused, for every call that has `read-files`. The path may be absolute, start with `~`, or climb out with `..`. A link that resolves outside the places is refused too. The model is told why, in plain words.

- **R2.** A read inside the repository is allowed, as today. So is a read of the old copy by any call of a run that has one, of a test folder the call is given, and of the call's own notes file and stage scratch.

- **R3.** A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so.

- **R4.** No change to the token folder rule or to the web-search secret check.

## Scope

- **Code:** `core/router/tool-hook.sh`, and where needed the router's tool wiring.

- **ADR:** ADR-004 and ADR-003 §4.

- **Tests:** the tool-hook tests.

Found during #2650 (security and red-team lenses, rounds 1–2). Main has this today; #2650 did not add it.
