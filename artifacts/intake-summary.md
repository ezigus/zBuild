## intake — pass

- 9 requirement(s): RQPATH-1, RQDENY-1, RQSECR-1, RQADR4-1, RQDOC-1, RQOUTS-1, RQINSI-1, RQREDA-1, RQKEEP-1

- RQPATH-1: A stage's file reads (`Read`, `Grep`, `Glob`) stay inside the places it may read: the repository under work; the old copy, for a judge; the test folders it is given.
- RQDENY-1: The tool hook refuses a read of any other path and tells the model why, as it already does for a secret in a web search.
- RQSECR-1: What a read returns is held to the same secret check as text sent off the machine.
- RQADR4-1: **Amend ADR-004** (redaction chokepoint): a stage's file reads stay inside its places, and a read's result is held to the secret check.
- RQDOC-1: **Amend ADR-017 §12** (the tool words): `read-files` reads only the repository, the old copy and the given test folders.
- RQOUTS-1: A `Read`, `Grep` or `Glob` of a path outside the repository is refused, for every call that has `read-files`. The path may be absolute, start with `~`, or climb out with `..`. A link that resolves outside the repository is refused too. The model is told why, in plain words.
- RQINSI-1: A read inside the repository is allowed, as today. So is a read of the old copy for a judge, and of a test folder the call is given.
- RQREDA-1: A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so.
- RQKEEP-1: No change to the token folder rule or to the web-search secret check.
- the requirements changed since the last run:
  - added: RQPATH-1 A stage's file reads (`Read`, `Grep`, `Glob`) stay inside the places it may read: the repository under work; the old copy, for a judge; the test folders it is given.
  - added: RQDENY-1 The tool hook refuses a read of any other path and tells the model why, as it already does for a secret in a web search.
  - added: RQSECR-1 What a read returns is held to the same secret check as text sent off the machine.
  - added: RQADR4-1 **Amend ADR-004** (redaction chokepoint): a stage's file reads stay inside its places, and a read's result is held to the secret check.
  - added: RQDOC-1 **Amend ADR-017 §12** (the tool words): `read-files` reads only the repository, the old copy and the given test folders.
  - added: RQOUTS-1 A `Read`, `Grep` or `Glob` of a path outside the repository is refused, for every call that has `read-files`. The path may be absolute, start with `~`, or climb out with `..`. A link that resolves outside the repository is refused too. The model is told why, in plain words.
  - added: RQINSI-1 A read inside the repository is allowed, as today. So is a read of the old copy for a judge, and of a test folder the call is given.
  - added: RQREDA-1 A read whose result holds text that looks like a secret value (`scripts/lib/secret-patterns.sh`, the one definition) is refused or redacted before the model sees it, and the run says so.
  - added: RQKEEP-1 No change to the token folder rule or to the web-search secret check.
- note: line 21: type of RQMOVE-1 is set already — kept as the model wrote it
- note: line 22: about of RQMOVE-1 is set already — kept as the model wrote it
- note: line 27: type of RQTEST-2 is set already — kept as the model wrote it
- note: line 20: a finding has no field kind — kept as the model wrote it
- note: line 26: a finding has no field kind — kept as the model wrote it
