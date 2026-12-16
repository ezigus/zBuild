# ADR-076 — Files stay under 500 lines: a lint, a never-shrink list and an always-shrink list

**Status:** Accepted (2026-11-30)
**Issue:** #2673 (from the review of #1608 runs 46318159393 and 46344283170)
**Related:** ADR-067 (`.zbuild/rules.md` holds the rules every stage is given), ADR-065 (budgets only go down — the same ratchet), ADR-066 (every ADR statement has a test)

## Context

`.zbuild/rules.md` says "Keep files under 500 lines", and every stage is given it. Nothing checked it. When this ADR was written, 57 tracked files were over 500 lines: 14 ADRs and other docs, one workflow, two data files, and 40 engine and test files, `core/pipeline/runner.sh` at 4,492 lines and `core/pipeline/cycle-orchestrator.sh` at 3,060 among them. A rule that lives only in prose is a missing test (rules.md: "Every ADR statement has a test").

Some files never need to be smaller: a document says what it has to say, a workflow cannot be split into files GitHub would still run as one, and the test-durations file holds at most one line per test. The rest can be split, but splitting 40 files at once would be one enormous change nobody could review. They are split when work touches them.

## Decision

### 1. A file over 500 lines fails the lint

`scripts/lib/lint-file-size.sh` (in `npm run lint` and the CI lint job) fails any file over 500 lines that neither list holds. It judges every tracked file (a `.gitignore` line cannot hide one git tracks) and the untracked files git does not ignore, names read as written (a name git quotes — a quote mark, backslash, tab or control character in it — is read in git's quoted form, so it matches no list entry or pattern, and its attributes are still asked for); a line is what `git grep -c ''` counts — a line ends at LF, the repository's line ending (`.editorconfig`) — every file read as text (a symlink is not read: a target inside the repository is judged under its own name) — a NUL byte or a `.gitattributes` line must not hide a script (a tracked file with a git `filter` attribute, Git LFS say, or a `working-tree-encoding` fails: a checkout holds a pointer or another encoding's lines, not the file; the repository uses neither), and the repository holds no binary file (one that ever must be over 500 lines goes on the never-shrink list, with its review); `legacy-DoNotUse/` is not read: it is frozen (ADR-002), and keeping it frozen is not this lint's job. Git's colour and quoting settings do not change what is read, and anything `git grep` says that is not a file's count — a file it cannot read included, which it reports while still exiting 0 — fails the lint. A git grep, diff, ls-tree or show that fails fails the lint and shows git's error; it never reads as "no files", "no change" or "no list". A starting commit git cannot find, for any reason, gives §3's warning. Every line the lint prints starts with its name, or is its own `::warning::`, and holds no control character, so no file name or pattern can forge a CI annotation.

### 2. The never-shrink list: files that never need to be smaller

`config/file-size-never-shrink.txt` holds patterns (bash globs; `*` crosses `/`): ADRs and every other doc (`docs/*.md`, and the READMEs, `CHANGELOG.md` and `CLAUDE.md` — not every `*.md`: a prompt is not a doc), workflows (`.github/workflows/*.yml`) and `tests/test-durations.tsv`. **Adding a line needs a human's review**: whether a file can be split is a judgement the lint cannot make, so a person makes it, in the PR that adds the line. The list file says so at its top, and the lint names every pattern the branch added (against the commit it started from) in one warning on the CI run, as written (a `%` escaped), so the review sees it however many there are. A file a pattern holds is not judged by its size: what is placed at such a path (code renamed to a README, say) is the review's to see in the diff. A file the always-shrink list holds is judged by that list even when a pattern matches it.

### 3. The always-shrink list: files over 500 today, each split when work touches it

`config/file-size-always-shrink.txt` holds `<lines>|<path>` for each other file that was over 500 lines when this ADR came in, with its count then. The lint fails:
- a listed file grown past its count;
- a listed file the change edits (since the commit the branch started from, committed or not) that is not shorter than its count at that commit, or whose count is not lowered to its new length — it shrinks over time, and under 500 its entry goes (amended 2026-12-07, below);
- a listed file now at or under 500 (500 included), or gone, whose entry is still there;
- an entry that is not `<lines>|<path>` or `<lines>|<path>|own-lint`, `<lines>` a plain decimal number (a leading zero would be read as octal);
- against the commit the branch started from: an entry the branch adds, or a count the branch raises. Nothing is ever added to this list; it only gets shorter.

The CI lint job checks out main's history so the starting commit is found. When none is found, the lint says so in a warning the CI run shows, and judges counts only. A list missing at the starting commit (its first appearance) is not judged against it; whether it was there is read from the commit's tree, so a stored copy that cannot be read fails the lint rather than reading as missing.

### 4. A list another lint already shrinks is marked `own-lint`

`config/test-determinism-baseline.txt` lists the tests that predate "tests are deterministic"; its own lint removes a line as each test is fixed and refuses any new one. Its length is the number of tests still to fix, not code that could be split, so it is marked `own-lint`: editing it does not have to bring it under 500. It still may never grow past its count. The mark is never added to an entry that did not have it.

## Consequences

- A change to one of the 40 files carries the split of that file with it. The shared-record work (#2675–#2681) will touch several, `runner.sh` and `cycle-orchestrator.sh` likely among them. As a working practice (not checked by the lint), that work puts each split first, in a PR that only moves code, so a review reads a move or a change, never both.
- `.zbuild/rules.md` keeps its one line and points here.

## Implementation Notes

- `scripts/lib/lint-file-size.sh` counts lines with two `git grep -c ''` calls (tracked files, then untracked ones git does not ignore) and asks `git check-attr --stdin` for `filter` and `working-tree-encoding` on the tracked files. Every git call goes through one helper that fails the lint, with git's own message, on an error.
- The starting commit comes from `scripts/lib/merge-base.sh` (`zbuild_resolve_merge_base_v`); the CI lint job checks out with `fetch-depth: 0` so it resolves there.
- `config/file-size-always-shrink.txt` was written once, from the counts on main when this ADR came in; it is never regenerated, only shortened by hand as files are split.

## Amendment 2026-12-07 (#2678) — a listed file shrinks over time

Decided with the user (2026-12-07: "the goal is to shrink it over time — fix the issue while also trying to keep shrinking the file"): a change that edits a file on the always-shrink list no longer has to bring it under 500 in that change. It makes the file shorter than its count at the commit the branch started from, and lowers its count to the file's new length; once under 500 the entry goes, as before. A change still never grows a listed file, and nothing is added to the list. First use: `core/pipeline/runner.sh` 4492 → 4336, its contract-reader seam moved to `core/pipeline/runner-self-grade.sh`.

## Amendment 2026-12-16 (#2743) — §5: a function stays short

### 5. A function over 250 lines fails the lint

`scripts/lib/lint-function-size.sh` (in `npm run lint` and the CI lint job) fails any bash function in the engine's code — `core/`, `scripts/` and `plugins/` (their `tests/` folders aside) and `scripts/zbuild`; `legacy-DoNotUse/` is not read — longer than 250 lines, unless `config/function-size-always-shrink.txt` holds it. A function runs from its `name() {` line (or `function name {`, or a body in `( … )`, a comment after the brace allowed) to the `}` (or `)`) that starts a line at the same indent, both counted; a heredoc's lines are text, not code, so a bare `}` in one does not end the function; one defined inside another is measured on its own, and the outer one counts all its lines; a one-line function is not measured. A file the lint cannot read fails it, named; a tracked file deleted but not staged is skipped. With no commit the branch started from found, a warning says the list's shrink rule was not checked. The list holds `<lines>|<path>|<function>` for each function that was over 250 when this section came in (14 of them, written after the first split, `_tpl_translate_new_shape`, landed in the same change; decided with the user 2026-12-16: the limit is 250), with its length then, and only shrinks: a listed function never grows past its count; one split to 250 lines or fewer, or no longer there, fails until its entry is removed; against the commit the branch started from, an entry the branch adds or a count it raises fails. A long function is split into named steps, each a function of its own, the parent reading as the list of steps in order (#2743 splits the four biggest engine functions this way, one PR each, each taking its function off the list).

## Enforced by

- §1 → `tests/unit/lint-file-size-test.sh` F1 (a new file over 500 fails, named, with its count), F2 (exactly 500 passes; a line ends at LF), F13 (`npm run lint` and the CI lint job run it), F11 (a binary file and a script with one NUL are counted; an ignored file and `legacy-DoNotUse/` are not), F16 (`.gitattributes` cannot hide a file), F17 (a git grep that fails fails the lint, saying so), F19 (so does a git diff, ls-tree or show, real git with its objects made unreadable, with git's own message), F25 (a file git cannot read fails, in git's words), F26 (a symlink is not read; its target is judged under its own name), F27 (a tracked file a `.gitignore` line matches is still counted), F28 (a tracked file with any filter or a working-tree-encoding fails; an unset one passes; `legacy-DoNotUse/` is not read), F29 (a name git quotes is read in git's quoted form — a long `docs/` name with a quote mark fails — and is still asked for its attributes), F14 (a starting commit git cannot find gives a warning), F23 (a colour setting does not change what is counted), F20 (every printed line starts with the lint's name and holds no control character), F21 (a non-ASCII name is read as written)
- §2 → `tests/unit/lint-file-size-test.sh` F3 (docs, READMEs, workflows and test-durations.tsv pass, committed or not, silently; a long prompt file, and code under docs/, fail), F13 (the real list holds those patterns and the human-review line), F15 (an added pattern is named in a warning asking for a human's review, several in one warning; an always-shrink entry wins over a pattern), F24 (a `%` in an added pattern reaches the warning as written)
- §3 → `tests/unit/lint-file-size-test.sh` F4 (grown past its count), F5 (untouched passes), F6 (edited: shorter than its count at the branch's start, its count lowered to its new length, though over 500; committed or not), F7 (under 500 or emptied with its entry kept; removed passes), F8 (gone), F10 (an entry added, a count raised), F12 (the list's first appearance is not judged against a base without it), F13 (the CI lint job checks out main's history), F14 (with no starting commit, counts are still judged and a warning says what was not checked), F18 (a malformed entry fails, named — a misspelt mark too), F19 (a list missing at the starting commit is not a failure; one whose stored copy cannot be read fails), F22 (a leading-zero count is malformed, so it cannot turn the own-lint cap off)
- §4 → `tests/unit/lint-file-size-test.sh` F9 (the own-lint file shrinks while over 500 when edited; never grows), F10 (an own-lint mark added fails), F13 (the determinism baseline is marked own-lint)
- §5 → `tests/unit/lint-function-size-test.sh` FS1 (a new function of 251 lines fails, named with its file and length; 250 passes), FS2 (a function inside another measured on its own, the outer one counting all its lines; a one-line function passes; `function name {`, a comment after the brace and a `( … )` body read too; a heredoc's `}` does not end a function), FS3 (a listed function within its count passes; grown fails), FS4 (at or under 250, or gone, fails until its entry is removed), FS5 (an entry added, a count raised), FS6 (tests/, a plugin's tests/ and legacy-DoNotUse/ are not read), FS7 (a malformed entry fails, named), FS8 (`npm run lint` and the CI lint job run it, the CI step named with the limit), FS9 (a file it cannot read fails, named; a tracked file deleted but not staged is skipped; the rest is still measured), FS10 (no starting commit found: a warning)
