# ADR-076 — Files stay under 500 lines: a lint, a never-shrink list and an always-shrink list

**Status:** Accepted (2026-11-30)
**Issue:** #2673 (from the review of #1608 runs 46318159393 and 46344283170)
**Related:** ADR-067 (`.zbuild/rules.md` holds the rules every stage is given), ADR-065 (budgets only go down — the same ratchet), ADR-066 (every ADR statement has a test)

## Context

`.zbuild/rules.md` says "Keep files under 500 lines", and every stage is given it. Nothing checked it. When this ADR was written, 57 tracked files were over 500 lines: 14 ADRs and other docs, one workflow, two data files, and 40 engine and test files, `core/pipeline/runner.sh` at 4,492 lines and `core/pipeline/cycle-orchestrator.sh` at 3,060 among them. A rule that lives only in prose is a missing test (rules.md: "Every ADR statement has a test").

Some files never need to be smaller: a document says what it has to say, a workflow cannot be split into files GitHub would still run as one, and the test-durations file holds one line per test. The rest can be split, but splitting 40 files at once would be one enormous change nobody could review. They are split when work touches them.

## Decision

### 1. A file over 500 lines fails the lint

`scripts/lib/lint-file-size.sh` (in `npm run lint` and the CI lint job) fails any file over 500 lines that neither list holds. It judges tracked files and untracked files git does not ignore; a line is what `git grep -c ''` counts; `legacy-DoNotUse/` is not read. A file is binary, and not counted, by its content — a NUL in its first 8000 bytes — never by `.gitattributes`, which could otherwise call any text file binary. A git that fails outright fails the lint and shows git's error; it never reads as "no files".

### 2. The never-shrink list: files that never need to be smaller

`config/file-size-never-shrink.txt` holds patterns (bash globs; `*` crosses `/`): ADRs and every other doc (`docs/*`, and the READMEs, `CHANGELOG.md` and `CLAUDE.md` — not every `*.md`: a prompt is not a doc), workflows (`.github/workflows/*`) and `tests/test-durations.tsv`. **Adding a line needs a human's review**: whether a file can be split is a judgement the lint cannot make, so a person makes it, in the PR that adds the line. The list file says so at its top, and the lint names each pattern the branch added (against the commit it started from) in a warning on the CI run, so the review sees it. A file the always-shrink list holds is judged by that list even when a pattern matches it.

### 3. The always-shrink list: files over 500 today, each split when work touches it

`config/file-size-always-shrink.txt` holds `<lines>|<path>` for each other file that was over 500 lines when this ADR came in, with its count then. The lint fails:
- a listed file grown past its count;
- a listed file the change edits (since the commit the branch started from, committed or not) that is still over 500 — the change brings it under 500 and removes its entry;
- a listed file now at or under 500, or gone, whose entry is still there;
- an entry that is not `<lines>|<path>` or `<lines>|<path>|own-lint`;
- against the commit the branch started from: an entry the branch adds, or a count the branch raises. Nothing is ever added to this list; it only gets shorter.

The CI lint job checks out main's history so the starting commit is found. When none is found, the lint says so and judges counts only.

### 4. A list another lint already shrinks is marked `own-lint`

`config/test-determinism-baseline.txt` lists the tests that predate "tests are deterministic"; its own lint removes a line as each test is fixed and refuses any new one. Its length is the number of tests still to fix, not code that could be split, so it is marked `own-lint`: editing it does not have to bring it under 500. It still may never grow past its count. The mark is never added to an entry that did not have it.

## Consequences

- A change to one of the 40 files carries the split of that file with it. The shared-record work (#2675–#2681) will touch several, `runner.sh` and `cycle-orchestrator.sh` likely among them. As a working practice (not checked by the lint), that work puts each split first, in a PR that only moves code, so a review reads a move or a change, never both.
- `.zbuild/rules.md` keeps its one line and points here.

## Enforced by

- §1 → `tests/unit/lint-file-size-test.sh` F1 (a new file over 500 fails, named, with its count), F2 (exactly 500 passes), F11 (a binary file and `legacy-DoNotUse/` are not counted), F13 (`npm run lint` and the CI lint job run it), F16 (`.gitattributes` cannot make a text file binary), F17 (a git that fails outright fails the lint, saying so)
- §2 → `tests/unit/lint-file-size-test.sh` F3 (docs, READMEs, workflows and test-durations.tsv pass; a long prompt file fails), F13 (the real list holds those patterns and the human-review line), F15 (an added pattern is named in a warning asking for a human's review; an always-shrink entry wins over a pattern)
- §3 → `tests/unit/lint-file-size-test.sh` F4 (grown past its count), F5 (untouched passes), F6 (edited and still over 500, committed or not), F7 (under 500 with its entry kept; removed passes), F8 (gone), F10 (an entry added, a count raised), F12 (the list's first appearance is not judged against a base without it), F13 (the CI lint job checks out main's history), F14 (with no starting commit, counts are still judged and the lint says what it did not check)
- §4 → `tests/unit/lint-file-size-test.sh` F9 (the own-lint file shrinks while over 500 when edited; never grows), F10 (an own-lint mark added fails), F13 (the determinism baseline is marked own-lint)
