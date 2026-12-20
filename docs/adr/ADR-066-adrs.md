# ADR-066 — ADRs: one per topic, every statement tested

**Status:** Live

## Decision

### §1 — One ADR per topic, in one form

Each ADR covers one topic and says only what is true today; git keeps the history. It has a `**Status:**` line (Live or Retired), `## Decision` with numbered sections (`### §n — <rule>`, present tense, one rule each), `## Why` in a few lines, and `## Enforced by`. A change to a rule edits the ADR's text in the same PR; there are no amendment sections and no amendment notes. An ADR names no issue: the PR that changes it cites the issue.

### §2 — Every statement has a test

Every live ADR has an `## Enforced by` section naming, per section, the test or lint that enforces it, and the labels in that test. A rule that lives only in an ADR's prose is a missing test. `npm run lint` fails a live ADR without the section, a section naming a file that does not exist, and a label the named test does not hold. `config/adr-enforcement-baseline.txt` lists live ADRs without the section; it is empty and stays so.

### §3 — ADRs do not contradict each other

A decision that changes a rule another ADR states edits that ADR in the same PR.

### §4 — Every issue rests on an ADR

An issue cites the ADR and section it implements; if none covers the change, the issue first adds or edits one. The issue form requires it.

### §5 — Every citation resolves

A citation `ADR-nnn` or `ADR-nnn §n` anywhere in the repository — code, tests, config, docs — names an ADR that exists and sections it has, each one in a list or range. The frozen legacy tree, the dated audits and the changelog record history as written and are not checked, nor an ADR-9xx number in a test, kept for its fixtures. A citation not in that one form (`ADR-nnn §n`; a list `§n, §m`; a range `§n–§m`), or wrapped onto the next line, is read the same way: the first fails, the second is checked whole.

## Why

Rules scattered across amendments are rules nobody can find; a rule no test holds is a rule nobody keeps.

## Enforced by

- §1 → `tests/unit/docs-adr-structure-test.sh` F1–F8
- §2 → `tests/unit/lint-adr-enforced-by-test.sh` A1, A2, A12
- §3 → applied in review
- §4 → `tests/unit/lint-adr-enforced-by-test.sh` A8
- §5 → `tests/unit/lint-adr-citations-test.sh` C1, C2, C3, C4, C5, C6, C7, C8, C9, C10, C11
