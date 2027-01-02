## intake — pass

- 12 requirement(s): RQPLAC-1, RQHOOK-1, RQSECR-2, RQADR4-2, RQADR3-1, RQOUT-1, RQPATH-2, RQLINK-1, RQWHYT-1, RQALLW-1, RQALLW-2, RQRSLT-1; 1 limit(s): RQLIMT-1

- RQPLAC-1: A stage's file reads (`Read`, `Grep`, `Glob`) stay inside the places it may read:
- RQHOOK-1: The tool hook refuses a read of any other path and tells the model why, as it already does for a secret in a web search.
- RQSECR-2: What a read returns is held to the same secret check as text sent off the machine.
- RQADR4-2: Amend ADR-004 (redaction chokepoint): a stage's file reads stay inside its places, and a read's result is held to the secret check.
- RQADR3-1: Amend ADR-003 §4 (the call's hook guards what the words let through): `read-files` reads only the call's places: the repository, the old copy, the given test folders, its notes file and its stage scratch.
- RQOUT-1: A `Read`, `Grep` or `Glob` of a path outside the call's places is refused, for every call that has `read-files`.
- RQPATH-2: The path may be absolute, start with `~`, or climb out with `..`.
- RQLINK-1: A link that resolves outside the places is refused too.
- RQWHYT-1: The model is told why, in plain words.
- RQALLW-1: A read inside the repository is allowed, as today.
- RQALLW-2: So is a read of the old copy by any call of a run that has one, of a test folder the call is given, and of the call's own notes file and stage scratch.
- RQRSLT-1: A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so.
- RQLIMT-1: No change to the token folder rule or to the web-search secret check. (limit)
