## intake — pass

- 9 requirement(s): RQPATH-1, RQDENY-1, RQSECR-1, RQADR4-1, RQDOC-1, RQOUTS-1, RQINSI-1, RQREDA-1, RQKEEP-1

- RQPATH-1: the issue's words changed: A stage's file reads (`Read`, `Grep`, `Glob`) stay inside the places it may read: the repository under work; the old copy of the code, for any call of a run that has one; the test folders it is given; the call's own notes file and its stage scratch (`ZBUILD_STAGE_SCRATCH`), which the engine tells it to read and write.
- RQDENY-1: The tool hook refuses a read of any other path and tells the model why, as it already does for a secret in a web search.
- RQSECR-1: What a read returns is held to the same secret check as text sent off the machine.
- RQADR4-1: **Amend ADR-004** (redaction chokepoint): a stage's file reads stay inside its places, and a read's result is held to the secret check.
- RQDOC-1: the issue's words changed: **Amend ADR-003 §4** (the call's hook guards what the words let through): `read-files` reads only the call's places: the repository, the old copy, the given test folders, its notes file and its stage scratch.
- RQOUTS-1: the issue's words changed: A `Read`, `Grep` or `Glob` of a path outside the call's places is refused, for every call that has `read-files`. The path may be absolute, start with `~`, or climb out with `..`. A link that resolves outside the places is refused too. The model is told why, in plain words.
- RQINSI-1: the issue's words changed: A read inside the repository is allowed, as today. So is a read of the old copy by any call of a run that has one, of a test folder the call is given, and of the call's own notes file and stage scratch.
- RQREDA-1: A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so.
- RQKEEP-1: No change to the token folder rule or to the web-search secret check.
- the requirements are the same as the last run's
