# ADR-065 — Limits and cost: what the engine never does, and what it may cost

**Status:** Live
**Design:** Engine → Limits

## Decision

### §1 — What the engine never does

It never names a stage or reads what a stage's output means; it checks only that output meets the standard. It keeps no records of its own and no shared store: records live only in each stage's output. It never reads a verdict to decide what happens next, never changes a record its raiser did not change, never lets a model write JSON, never names a model in code, and never sends model-bound text unredacted.

### §2 — What a stage never does

It never changes another stage's record (it answers instead), never names another stage, its output or its file, never writes records except through the record library, never calls a model except through the router, and never stops the run: only the engine stops a run.

### §3 — The process count is a tested contract

The engine's process and exec counts on the mocked full run are held by `tests/e2e/fork-budget-test.sh`, which traces the run and names the top call sites when it fails. The cost is also held in two parts: what one more dispatch costs, and start-up. A wait whose repeat count is elapsed time is marked `# fork-budget-exempt: <why>` and not counted; the mark is never for work.

### §4 — Budgets only go down

A change to work zBuild already does never raises what it costs, and a change that lowers it lowers the budgets to a small margin above the new measure. New work that must cost more says why beside the budget it raises.

### §5 — Cheap by construction

- One write per step: one jq and one move; no process per record.
- A memo is filled once, in the parent shell, before anything reads it from a subshell.
- Plugin discovery's memo file is named by a checksum of its whole key, taken by the shell: no length of path makes two keys share a file.
- A reader over many files forks once, never once per file or key.
- The producer index and a stage file's records declarations are built once for each time what they come from changes, not again in every shell that asks (each model call runs in a fresh shell): they are kept in files named by a checksum of their key, taken only while newer than everything they were built from (the engine code that builds them included), and written and read by the shell with no process.
- A prompt composed from strings is put together in the shell: no folder or file is made, written, read back and removed for it.
- Path and file idioms use the shell's own forms (`${p%/*}`, `${p##*/}`, `$(<f)`), never a process.
- A record is read NUL-separated, never tab-separated. One writer puts text into markdown, escaped where it enters it; one writer and reader handle JSON strings in the shell.
- An emit from a signal trap does not wait on its own lock. A cleanup RETURN trap clears itself.
- The test runner orders test files by their measured time: first by what this machine measured, kept in a cache outside git, then by the committed seed `tests/test-durations.tsv`. The seed lists only test files the suite runs, each once; a file in neither starts first.

### §6 — Files and functions stay short

A file over 500 lines fails the lint (`scripts/lib/lint-file-size.sh`) unless a list holds it: `config/file-size-never-shrink.txt` (docs, workflows; adding to it needs a person's review) or `config/file-size-always-shrink.txt` (files over 500 when the rule came in). A listed file never grows; a change that edits one makes it shorter and lowers its count; under 500 its entry goes, except a list another lint already shrinks (`own-lint`). A function over 250 lines fails the lint the same way. A longer file is split, move only, before it is changed. The lint judges tracked files and untracked ones git does not ignore; a tracked file with a `filter` or `working-tree-encoding` attribute fails; a pattern a branch adds to the never-shrink list is named for a person's review; a branch adds no entry to the always-shrink list and raises no count.

## Why

What is held by a test stays small; what is only intended grows.

## Enforced by

- §1 → `tests/unit/engine-keeps-only-stage-outputs-test.sh`; `tests/unit/redaction-chokepoint-test.sh`
- §2 → `tests/unit/lint-record-readers-test.sh`; `tests/unit/plugin-route-source-guard-test.sh`
- §3 → `tests/e2e/fork-budget-test.sh`; `tests/unit/fork-census-test.sh`
- §4 → `tests/e2e/fork-budget-test.sh`
- §5 → `tests/unit/event-bus-emit-cost-test.sh`; `tests/unit/manifest-index-test.sh`; `tests/unit/yaml-get-cache-test.sh`; `tests/unit/md-text-test.sh`; `tests/unit/lint-json-text-test.sh`; `tests/unit/return-trap-test.sh`; `tests/unit/lint-test-durations-test.sh` D2, D6; `tests/unit/test-order-cache-test.sh`; `tests/unit/discover-plugins-memo-test.sh` SPEC-12; `tests/unit/prompt-draw-cost-test.sh` M1–M7, D1–D6 (read once for each change, with no program), P1 (composed in the shell)
- §6 → `tests/unit/lint-file-size-test.sh` F10, F11, F15, F28; `tests/unit/lint-function-size-test.sh` FS1, FS3, FS5, FS13
