## intake — fail

- the issue needs rewriting: 1 of 9 requirement(s) no longer hold against the repository as it is — RQDOC-1 is about something that no longer exists; each finding says what the issue could ask instead

- RQDOC-1 (**Amend ADR-017 §12** (the tool words): `read-files` reads only the repository, the old copy and the given test folders.) is about something that no longer exists: ADR-017 has been deleted and its content merged into other ADRs, so there is no ADR-017 §12 to amend; the tool words are now in ADR-003 §3 and the hook's guards in ADR-003 §4 — ACCEPTED IF: the issue asks to amend ADR-003 (§3 or §4) to say that `read-files` reads only the permitted places — docs/adr/ADR-003-model-calls.md | A stage file lists every model call its stage makes, by name, with its tools in zBuild's words:
