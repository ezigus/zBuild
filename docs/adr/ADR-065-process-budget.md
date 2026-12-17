# ADR-065 — Process budget: the engine's fork count is a tested contract

**Status:** Accepted (2026-09-19); amended 2026-12-16 (#2743, §5: a cleanup RETURN trap clears itself; budgets lowered); amended 2026-12-14 (audit D2/D3, §2 §5: a stage's inputs handed on as a list; budgets lowered); amended 2026-12-06 (#2677, §5: an atomic write copies its payload by the shell; budgets lowered); amended 2026-11-27 (#2640, §5: a record is read NUL-separated, never tab-separated); amended 2026-11-27 (§5: one writer of text into markdown, escaped where it enters it); amended 2026-11-27 (§5: one JSON string writer and reader for the shell; git names read as git gives them, -z); amended 2026-11-26 (#2615, §5: the parts digest takes the fast path past the shell limit; §1: the census names a process once); amended 2026-11-20 (#2573, §2 §6: each budget sits a small margin above its measure); amended 2026-11-15 (#2548, §6: the start-up is held in total); amended 2026-11-02 (#2456, §5: an emit from a signal trap does not wait on its own lock); amended 2026-11-05 (#2472, §6: the cost in two parts — one more dispatch, and start-up per plugin — each with a budget and a floor); amended 2026-12-13 (#2737, §2: the per-dispatch measure written at 408)
**Issue:** #2151
**Related:** ADR-001 (Discovery + lockfile), ADR-012 (test tiering), ADR-053 (test flake policy — the serial-pin cap that also needs an amendment to raise), ADR-041 (the fd-9 lock discipline the trace harness must respect)

## Context

zBuild is bash. Every `$(jq …)`, `$(dirname …)`, `$(awk …)` is a fork and an exec, and the
engine does them by the thousand: on 2026-09-19 `source core/pipeline/runner.sh` execs 1,375
processes before any stage runs (1,050 of them `awk`), and a mocked seven-stage pipeline run
(`tests/golden/parity/run-fixture.sh`) execs about 7,100. The suite is therefore fork-bound, not
compute-bound: #1840 run 1 (35184719395) spent 4,910 of its 6,989 CPU-seconds in the kernel
creating processes. Fork throughput scales with cores, so the same suite takes ~15 minutes on a
10-core Mac and ~58 minutes inside the daemon's `test` stage on a 4-vCPU GitHub runner — the
single largest cost in every long run. Buying larger runners was considered and rejected: it
hides the cost rather than removing it.

A census by call site (bash xtrace with `PS4='+@${BASH_SOURCE[0]-}:${LINENO}@ '`) put a third
of the mocked run's execs on one line — `core/pipeline/input-resolve.sh:113`, an awk per manifest
inside `_inputs_scan_manifests`, whose memo is never filled in the parent shell and whose every
caller runs it inside `$( )`: 41 calls × 55 manifests. The next third is `yaml_cache_prewarm`
(one awk per manifest per key, 55 × 12) and the event bus (a `sed` per key and value, a `jq` per
key, a `date` and a `mkdir` per event). None of this is inherent; all of it was invisible because
nothing measured it.

## Decision

### §1 — The number is a contract

The engine's external process count on the mocked full run is a tested quantity, held by
`tests/e2e/fork-budget-test.sh` as `FORK_BUDGET`. The test runs the parity fixture under bash
xtrace (`BASH_ENV` injecting `set -x`, `PS4` stamping `source:line`, `BASH_XTRACEFD=7` — fd 3 is
stage-io, 8 is coverage, 9 is flock), classifies each traced command word as external when the
test shell resolves it to a file on `PATH` (or it is one of the fixture's mocks), and asserts the
total is within budget. Its failure output is the diagnosis: the top call sites and per-file
totals, so the next reader starts where the forks are.

> **Amended 2026-09-30 (#2236).** The count must not depend on load. The same tree measured 4,528
> alone and 4,610 inside a full `npm test`: the worker pool's wait loop
> (`core/orch/local_engine.sh`) ran `sleep 0.1` and `date +%s` once per poll, so it counted elapsed
> time, not code (18 polls quiet, 44 under load). The clock read is now `$EPOCHSECONDS`, a builtin,
> and a wait whose repeat count is elapsed time carries `# fork-budget-exempt: <why>` on its line. The
> test lists marked sites apart ("exempt waits") and does not count them. The marker is only for a
> poll's wait, never for work: a marked line that execs anything other than the wait hides real forks.

### §2 — The budget only ratchets down

A PR that removes forks lowers `FORK_BUDGET` to just above its new measurement. A PR that must
raise it says why in an amendment to this ADR (the ADR-053 §5 precedent for the serial-pin cap).
"It is only a few hundred more" is not a reason; the run-4 postmortem of #1840 is what a few
hundred per stage per iteration adds up to.

> **Amended 2026-10-01 (#1842): raised to 6,340, with the reason.** The measured fixture
> (`tests/golden/parity/run-fixture.sh`) was not running what production runs:
> - Its mock repo was never a git repo. `/usr/bin/env git init` resolved to the fixture's own mock `git`, which does nothing.
> - Its mock `rev-parse` answered with a made-up path.
> - Hydrate, build's diff and persist's snapshot therefore all failed fast and cheaply.
> - It ran `review-aggregator` over zero lenses. That "ready" review is what let `pr-open` open a PR (#1753), and #1842 now refuses it.
>
> The fixture now has a real repo and the production review family, one lens wide. That costs about 1,900 execs that a real run was always paying. Separately, the counter read words inside a quoted assigned value as commands (`v='review lens: security'` counted macOS's `security` binary). That accounted for 132 execs on main's fixture; SPEC-1b holds the fix. Measured: main's fixture 4,367 with the fixed counter, #1842's fixture 6,280 (macOS). The largest new site, persist's two `git` processes per artifact file, is #2249, which ratchets this back down.

> **Ratcheted 2026-10-02 (#2249): 6,340 → 5,740.** Persist staged each artifact with two `git` processes; it now stages a whole snapshot with two (`hash-object --stdin-paths`, `update-index --index-info`), and falls back to per-file staging only when a batch fails (#1878). The fixture's local git plumbing now reaches real git, so its snapshots save instead of failing fast. Measured 5,685 on macOS.

### §3 — A memo is only as good as its fill in the parent shell

`$( … )` and `< <( … )` fork: the child inherits every associative array the parent has filled
and can never write back. A memo that is consulted from a subshell but filled only inside one is
not a memo — `_inputs_scan_manifests` ran 2,255 awks with its `_IR_SCAN_KEY` guard "in place".
The rule: every per-run memo is filled once, in the parent, at a prewarm seam that runs before
anything reads it from a subshell (`core/pipeline/runner.sh` warms the yaml cache and discovery
at file scope before `core/orch/contract.sh` is sourced — #2105 — and again in `main()`). A memo
that cannot be filled in the parent, because the reader is a separately spawned plugin process,
may instead be file-backed under `$ZBUILD_STATE_DIR/runtime/` with an explicit flush and the
shared `ZBUILD_YAML_CACHE=0` kill switch — the `known-event-types.cache` (ADR-001 §Declared
events) and `mgraph-memo` (#2129) precedents.

### §4 — One pass, not one per key

A reader over N manifests forks once — `awk` with an `FNR == 1` reset over the whole file list —
never N times and never N × K for K keys. `eb_manifest_events`
(`core/event-bus/known-types.sh`) is the existing example. The manifest index (#2152) applies
this to the yaml prewarm and `_inputs_scan_manifests`.

### §5 — Named, not planned

The census also names the event bus's per-event processes, the `$(dirname` / `$(basename` /
`$(cat` idioms (363 / 59 / 235 sites in the engine; `${p%/*}`, `${p##*/}`, `$(<f)` are free),
`manifest_graph_collect`'s per-hit awk and `cksum`, and `validate_manifest`'s three direct awks
per manifest per walk. Each is a later ratchet; this ADR does not schedule them.

> **Amended 2026-10-10 (#1806): the event bus's per-event processes are gone.** One
> `eb_emit_event` used to start a `jq` per field plus one for the envelope, a `date`, a `mkdir`,
> and, with the SQLite mirror on, a `sed` per mirrored field (about 22 for an 11-field event). It
> now starts one `jq`, which builds the fields and the envelope together, and the jsonl lock's
> `flock`; the mirror adds its `sqlite3` and lock. The clock is `EPOCHREALTIME` read by the shell,
> which also gives macOS real milliseconds, and the SQL quoting is a parameter expansion. The
> fields reach `jq` as numbered `--arg` pairs, never a positional list, because `jq` reads
> options after `--args` and a value such as `-n` must stay a value.
> Ratcheted 5,480 → 5,040 (measured 4,991 on macOS).

> **Amended 2026-10-24 (round 4): the SQLite event mirror is removed.** Every event was written
> twice: to `events.jsonl`, which everything reads (`eb_query_events`, the status comment, the stage
> reports, the tests), and to `events.db`, which nothing read — the bus's own comments said so ("jsonl
> is the only read path", "a dropped row is harmless"). The copy cost a lock and a `sqlite3` on every
> event, about 9,600 processes in the 60 slowest test files alone. `eb_emit_event` now writes
> `events.jsonl` only; `ZBUILD_EVENTS_DB` is no longer read. `sqlite3` stays an optional tool for the
> memory-sqlite plugin, so `zbuild doctor` still checks for it. ADR-006, ADR-035 and ADR-041 are
> amended to match.

> **Amended 2026-10-24 (round 4): a call stays only if something needs it.** Every program on a
> path that runs for each file write, event or state update must have a reader or protect a
> guarantee:
> - `atomic_write` dropped its `df` free-space check (a full disk fails the write, which already
>   refuses and leaves the target untouched, #1773) and `mktemp` (the shell opens the temp file with
>   noclobber). It rotates a `.bak` only when asked (`--bak`), which only the state writers do,
>   because only state recovery reads a `.bak`. It tries `stat` in the platform's flavour first.
>   Replacing a file went from 10 programs to 4 on macOS.
> - `locked_state_update` names its work files in the shell, copies the state with the shell, and
>   reads the collision guard's run id, status and age with one `jq` against the shell's clock (no
>   `dirname`, `mktemp`, `cp` or `date`).

> **Amended 2026-10-26 (round 9): a dispatch's helpers fill a variable in the shell that asks.**
> Measured on the slowest pipeline test after round 8: 11,714 processes for three runs, about
> 775 at each run's start and about 55 for each stage. Most of the per-stage ones were not
> programs but `$( )` and `< <( )` copies of the engine shell, made to print one value. So:
> - The readers a dispatch uses after its stage (verdict, raw verdict, reason, disposition,
>   report, build kind, and the rc observation and narrowing) have `_v` forms that fill a
>   variable, and the cycle and parallel dispatch use them; a leaf stage still reads through
>   the printing forms. A test that steers a dispatch by replacing a printing reader routes
>   that reader's `_v` form to its stub (`zb_test_readers_through_stubs`).
> - The abort check, the halt and retry tests, and the rules block's notes path and time limit
>   are read in the shell too.
> - The stage's input index and prompt blocks are written in the dispatching shell, and so are
>   its deny list, scratch dir and write flag; the Previous work block reads each stage's output
>   roles there too.
> - `validate_manifest` runs its requires.core, events, router-budget, hook and contract checks
>   in its own shell; what is left is one `awk` for each of the three file readers.
> - A snapshot names its temp files in the shell, without `mktemp`, and works out a goal's
>   branch once a shell.
> - `atomic_write` reads the umask once, when `helpers.sh` loads: the engine never changes it,
>   and every subshell then inherits it.
> - The swallowed-call guard reads its ~3,700 lines in the shell: a `sed` for each line made
>   that one test file start 7,600 processes.
> - No caller passes a `_v` form a name the form declares local: the local would hide the
>   caller's variable from the nameref, and the answer is lost.

> **Amended 2026-10-25 (round 8): the shell's own work, once, in the shell that needs it.**
> Measured on the full suite: 2,531 CPU-seconds in 407 s, 57% of it kernel time, and in the
> slowest test 1.56 million shell commands in 18,745 processes, 11,800 of them `$( )` subshells.
> The program count (§1) could not see either, so the rules now cover the shell's own work:
> - A lookup in the manifest index is a table lookup; its work does not grow with the number of
>   plugins. The id/role → manifest maps are built from the index's arrays, not from its rows as
>   text, and asked through `_inputs_stage_manifest_v`, in the caller's shell: through `$( )`,
>   each lookup rebuilt them in a subshell whose fill died with it.
> - A template's stage time limits are read in one pass for every stage, when `load_template`
>   runs in the runner's shell, so every dispatch inherits them.
> - An event's repeated keys are found in one pass, not by comparing every pair.
> - The helpers called on every dispatch (the outcome check, the result's currency, the
>   watch-list expansion, the notes and blocks paths, the format check, the path resolver, the
>   deny list) fill a variable instead of printing into a `$( )`.
> - The e2e tier runs its files in parallel, like unit and integration, and lint's checker runs
>   its four batches at once (6 workers, not 3).

> **Amended 2026-10-25 (round 7): a file is read once per change; the clock, a file's folder and
> the manifest readers are the shell's.**
> - The damage check before each stage parses a JSON output once per change: a check that
>   passes leaves a mark made before it read the file, and a mark strictly newer than the file
>   means nothing has written it since (ADR-055 §9, amended). A failed check leaves no mark.
> - A stage's result is parsed once per change, however many readers ask: the runner reads it in
>   its own shell before its readers, each in its own `$( )`, and they inherit the parse while
>   its mark is newer than the file. The build kind comes from the same parse.
>   Both marks miss only a file put in place with an older timestamp (a move of an older file,
>   `cp -p`, `touch -t`); every other write is read again.
> - The state writers, the cycle's history row and stage-io's records take the time from the
>   shell's clock; a library finds its own folder with `${BASH_SOURCE[0]%/*}` (falling back to
>   the current folder for a bare name), and the per-round helpers use `zb_dirname_v`.
> - The router block, output formats and paths, a stage's time limit, a block's scalar, the
>   attempt facts and `yaml_get`'s uncached read are read by the shell, with the awk readers'
>   exact answers; they ran in the stage's own process, where no memo outlives it.
> - The event lock stays (ADR-041): unlocked appends depend on how each OS and shell writes.
>   An append that cannot open its lock or file no longer ends a `set -e` caller.

> **Amended 2026-10-25 (round 6): one cache key per path; the per-dispatch checks run in the
> shell.**
> - A manifest cache keys a path with `//` collapsed. The runner filled the caches from the env's
>   spelling of the plugins root (`$TMPDIR` ends in `/`) while stages read with `cd && pwd`'s,
>   so every stage rebuilt the index.
> - The write boundary's mark and check start only `git` (the root check once per shell, then
>   `status`), the `find` sweeps and the clock probe's `rm`; the directory names, marker,
>   writes-declaration read and changed-path comparison are done by the shell.
> - The producer index joins the flow in the shell before its memo check, and a
>   `manifest_graph_collect` memo hit reads its file and the manifest's id in the shell.
> - The manifest's outputs block (the primary output, each output's record, format and
>   summary flag) is read by the shell, with the awk readers' exact answers; the index follows a
>   plugin dir linked in by a symlink.
> - A run's default branch, persist's git dir and a stage's time limit are asked once per shell;
>   a trunk that does not resolve and a git-dir lookup that fails are asked again.
> - A stage dispatch starts no `dirname` (`zb_dirname_v`, holding dirname's answer), and its
>   `mkdir`/`rm` of runtime files run only when the dir is missing or the file is there; the goal
>   hash, the stage roles, the stage rules text, the short clock and stage-result's root are done
>   by the shell.

> **Amended 2026-10-25 (round 5): per-stage chores read once.** Sourcing the engine starts no
> process; a mocked run's programs came from chores repeated for every stage, file or event:
> - Persist's secret scan ran five programs per artifact file. It now runs two `grep`s over the
>   whole directory, and the per-file check only on the files they name, in the same order, so
>   the reported file and kind are unchanged.
> - The attempt record sums only outputs that can compare (one that exists now and had a sum
>   before), reads the manifest once per dispatch, and is written by one `jq`.
> - `atomic_write` opens its temp file with the mode it must end with, so a mode without an
>   execute bit needs no `chmod`; `atomic_replace` makes its temp name in the shell. It copies
>   its payload by the shell, not through `cat`; a payload holding a NUL, which a shell string
>   cannot hold, sends the rest to `cat` as it is (amended 2026-12-06, #2677).
> - An event whose fields are plain ASCII is written by the shell, byte for byte as `jq` would
>   write it; anything else still goes through `jq`. The lock stays: one append is not one atomic
>   write for a long line.
> - A router-knob lookup is one `awk`; a requires.core check strips `plugin.sh` once and parses
>   the list once.
>
> A mocked run went from 3,955 programs to 3,098, and from 5,852 processes to 5,255.

> **Amended 2026-10-24: more of the named sites are one pass.** The budget's run is one mocked
> pipeline (4,808 programs), but a single test file started up to 22,701, because tests run the same
> engine paths many times. `tests/lib/fork-census.sh <cmd...>` now counts any command, with the
> same counter the budget uses. Measured on the ten slowest files, these were the largest sites, and
> each now reads its input once:
> - `manifest_graph_collect` read every manifest's `id:` with its own `awk` on a miss, and a stage
>   bound by role (a review lens, the acceptance check) is always a miss. It is now one `awk` over all
>   of them. `manifest_graph_resolve_member`'s role walk read `provides.role` the same way and is
>   also one `awk`.
> - `validate_manifest` checked requires-present, requires.core-is-a-list, `summary` and `usage`
>   with four `awk`s per manifest, on every discovery walk. They are now one.
> - `atomic_write`, which every engine file write goes through, ran `dirname`, `tail` and `awk`
>   around its free-space `df`. The shell does that now.
> - The run-status comment read each field of each row and of the header with its own `jq`, and
>   each time shown cost a `jq` and a `date`. It now uses one `jq` per row and one for the header,
>   and the clock is shell arithmetic and `printf '%(…)T'`. The render test went from 22,701 to 4,612.
>
> Ratcheted 5,040 → 4,440 (measured 4,378 on macOS).

> **Amended 2026-10-24 (round 2): the suite's schedule, and discovery's memo across processes.**
> The full local suite took 519s on a 10-CPU Mac. Integration finished last: its serial-pinned files
> ran first, one after another (141s), before its pool started, and the pool took files
> alphabetically, so a 180s file could start last.
> - The pinned files now run one at a time in their own lane while the pool runs.
> - The pool starts files longest-first by `tests/test-durations.tsv`, written from a timing log by
>   `scripts/lib/test-durations.sh`. A file with no recorded time starts first. Results are still
>   reported in file order.
> - A tier runs at most 6 files at once by default, not 8. The tiers run together and starting
>   programs is what saturates the machine: 6 per tier took 473s where 8 took 519–531s and 4 took 527s.
> - `npm run lint` and CI's Lint job run `shellcheck` in three batches (102s → 47s alone).
> - §3 applied to discovery: the walk's answer is also kept in a file under the run's state (or the
>   data root). It is used only while nothing under the plugins tree, the disabled list or the
>   validator code is newer than it, so an in-place edit re-walks. A shell that never warmed the
>   in-shell memo, such as a test sourcing the registry or a plugin process, used to re-validate every
>   manifest on every lookup: `stage-resolution-parity-test.sh` went from 11,391 programs to 1,515.
>
> The machine stays saturated either way, so the next rounds cut work: the `$( )` subshells that
> copy a whole engine shell, not only the programs `FORK_BUDGET` counts.

> **Amended 2026-10-24 (round 3): subshells are counted, and the hot ones are gone.** A `$( )`
> around an engine function copies the whole engine shell. `FORK_BUDGET` cannot see that copy,
> yet in the 60 slowest test files there were 410,581 processes against 292,889 programs.
> `fork_census_processes` counts every process bash ran in, and the budget test now also holds the
> mocked run to `PROCESS_BUDGET`, which ratchets down like `FORK_BUDGET`. The rule: a hot path reads
> into a variable, through a `_v` function that takes the variable's name, not through `$( )`.
> - `yaml_get_v <var> <file> <key>` gives what `var="$(yaml_get …)"` gives, value and rc. A miss
>   fills the cache in the calling shell, where a miss inside `$( )` filled nothing. The registry,
>   the resolver, lifecycle, persona and the cycle code read manifests with it. The cache's
>   contract is unchanged: an in-place manifest edit needs `yaml_cache_flush`.
> - The same goes for declared output paths (`_registry_resolve_output_path_v`), a status-comment
>   row's times, summary and inputs, discovery's tree check (one `find`, read by the shell) and the
>   `manifest_graph` memo's file name (no `cksum`).
> - One discovery memo serves a whole test run: `scripts/run-tests.sh` sets
>   `ZBUILD_DISCOVERY_MEMO_DIR`, so each file no longer pays its own first walk.
>
> The full local suite went from 493s to 401s. Ratcheted `FORK_BUDGET` 4,440 → 4,380 (4,312 measured)
> and set `PROCESS_BUDGET` 6,220 (6,139 measured; main before this round measured 8,331).

### §5 amendment (2026-11-02, #2456) — an emit from a signal trap does not wait on its own lock

The events lock is taken in the caller's shell (a brace group with `9>lock`, no fork, #2407). A TERM or INT that lands while that group holds the lock runs the trap inside it, with fd 9 still open. The abort trap's emits then opened the lock again, waited 5 s each on their own shell, and dropped their events: the abort took 5 s per emit and recorded no `pipeline.aborted`, which on Ubuntu CI failed `runner-release-exit-paths-test.sh` SPEC-5 and the sigterm tests now and then.

`eb_emit_event` now marks the time it holds the lock. An emit that starts while the mark is set, which can only be a trap that interrupted this shell's own emit, writes its line at once without the lock. bash runs a trap between commands, so no line of the interrupted emit is half-written. An ordinary emit still takes the lock, and still starts no subshell. The other locks (`locked_state_update`, the cost ledger, the claim coordinator) take theirs in a subshell and are not affected.

### §6 (2026-11-05, #2472) — The cost in two parts, each with a budget and a floor

A total alone cannot say whether the engine got leaner: a stage or plugin added raises it, one removed lowers it, and neither is progress. A reduction is not always possible either: some changes add work that is needed. And dispatches are not equal, and much of the cost is not per dispatch at all, so a total divided by the run's dispatches would only move when the mocked run changes.

The mocked run's cost is therefore also measured in the two parts that drive it:

- **Per dispatch: what one more dispatch costs.** The same mocked run is traced a second time with three more review lenses: three more dispatches of a model stage. The extra processes and external execs over the extra `plugin.run.start` events, rounded up, are held by `DISPATCH_PROCS_BUDGET` and `DISPATCH_EXECS_BUDGET`. The fixture takes the lenses from `FIXTURE_LENSES`, and its template is unchanged without it.
- **Start-up, per plugin.** Everything traced before the first `plugin.run.start` (sourcing, discovery, the manifest checks), divided by the plugin manifests under `plugins/`, rounded up. It is held by `STARTUP_PROCS_PER_PLUGIN_BUDGET` and `STARTUP_EXECS_PER_PLUGIN_BUDGET`. *Amended 2026-11-15 (#2548):* the start-up is held in total, by `STARTUP_PROCS_BUDGET` and `STARTUP_EXECS_BUDGET` (465 and 234), which ratchet down like every budget; the per-plugin figures are the target they work towards. Removing four plugins cut the start-up (470 → 465 processes, 235 → 234 execs) but raised the per-plugin figure from 11 to 12: most of the start-up is not per plugin, so dividing it by fewer plugins made a cheaper engine read as a dearer one.
- **Each budget ratchets down like the totals (§2).** The totals keep the engine small; the parts show whether it is getting leaner for the work it does.
- **Each part has a floor, the goal the budgets are worked down to.** A floor is an estimate, sits below its budget while there is work to do, and is measured again once reached, not assumed.
  - **A dispatch:** 20 processes (a shell to isolate the plugin, one for the model call, a few for its time limit and watchers) and 50 execs (`jq` for its result and state ~10, `git` for the snapshot ~8, a lock for each event ~10, the scope and write checks ~4, safe writes ~6, the model call ~2).
  - **Start-up:** 1 process and 1 exec for each plugin.
- **First measured on 2026-11-05, macOS:**
  - one more dispatch cost 500 processes and 294 execs;
  - start-up cost 472 processes and 257 execs over 43 plugins, or 11 and 6 a plugin.
- Each change that lowers a budget records the new measurement in the history above it, as the totals do.

## Consequences

- A fork regression fails CI with its call site named, instead of surfacing months later as a
  slower daemon.
- Test authors get the harness for free: `bash tests/lib/fork-census.sh <cmd...>` prints the
  count, the top call sites and the per-file totals of any command; `fork_census_traced` and
  `fork_census_count` are the same two functions the budget test uses.
- The number is platform-sensitive at the margin (`gtimeout` vs `timeout`, `stat` flavours);
  the budget carries a small headroom and CI's e2e job is Linux-only, so the ratchet is set from
  the Linux number.

## Implementation Notes (#2151, #2152)

- `tests/lib/fork-census.sh` — `fork_census_traced` (the harness), `fork_census_count` (the
  classifier and tally), and a command-line census; `tests/e2e/fork-budget-test.sh` sources it and
  holds `FORK_BUDGET` with its ratchet history in the comment above it.
- `core/plugin-registry/manifest-index.sh` (#2152) — the first §4 application: one find + one awk
  fill `yaml_cache_prewarm` and `_inputs_scan_manifests`; `core/pipeline/runner.sh` fills the
  input-resolve maps at file scope right after sourcing `input-resolve.sh` (§3).
- Tests: `manifest-index-test.sh` (equivalence corpus, fork counts, the parent fill),
  `yaml-get-cache-test.sh` SPEC-9 (one awk per prewarm).

## Verification

`bash tests/unit/fork-census-test.sh` — SPEC-1 a canary script with one external exec counts
exactly 1 (the detector cannot go inert; moved from the budget test, #2575). `bash tests/e2e/fork-budget-test.sh` — SPEC-2 the mocked run still exits 0 under tracing;
SPEC-3 the trace names ≥ 20 source files and ≥ 1,000 execs (an fd-7-closed child traces to
stderr and must not pass as "under budget"); SPEC-4 total ≤ `FORK_BUDGET`. Red step: with the
counter stubbed, SPEC-1 fails `expected: 1, got: 0`.

## Amendment 2026-11-06 (#2476) — §5: the router checks an include only when it fails to load

`core/router/route.sh` ran `bash -n` on each of its 14 includes before sourcing it, every time a process
loaded the router: 52 programs in a mocked run. Each include is now sourced, and one that fails to load is
looked at then: a missing one is named, a broken one is named with bash's parse error, and one that merely
ended on a falsy statement loads on. Measured on macOS against main after #2477 (1,964 execs, 2,604
processes, 498 / 289 a dispatch): execs 1,911 (`FORK_BUDGET` 1975 → 1920), processes 2,546
(`PROCESS_BUDGET` 2610 → 2555), one more dispatch 485 processes and 277 execs (`DISPATCH_PROCS_BUDGET`
503 → 490, `DISPATCH_EXECS_BUDGET` 293 → 280).

## Amendment 2026-11-06 (#2480) — §5: a result with no numbered finding is not handed to jq

Previous work handed jq every earlier output that mentions findings, to list its numbered ones; a lens's own
result lists its findings unnumbered (they reach later stages through its routed results), so each was one
jq that printed nothing. #2480 reads every member's files of a map group, which would have made that one jq a
lens; a result is now handed to jq only when it holds a numbered finding (`_sp_has_numbered`). Measured on
macOS against main after #2476 (1,911 execs, 2,546 processes, 485 / 277 a dispatch): execs 1,903
(`FORK_BUDGET` 1920 → 1910), processes 2,538 (`PROCESS_BUDGET` 2555 → 2545), one more dispatch 483
processes and 275 execs (`DISPATCH_PROCS_BUDGET` 490 → 484, `DISPATCH_EXECS_BUDGET` 280 → 276).

## Amendment 2026-11-06 (#2482) — §5: the manifest check reads sourced files by the shell; the change bundle with no subshell

#2482 has issue-acceptance read the whole branch's change and design the commit the branch started from. Each
costs a merge-base, so the same PR takes back more than that:
- the manifest check reads which core files a plugin sources with one shell match, where it ran a `grep` for
  each provider of each plugin (`_requires_core_sources`);
- the change bundle and the merge-base are read into variables (`zbuild_change_bundle_v`,
  `zbuild_resolve_merge_base_v`), with no `$( )` around them, and the trunk is memoised in the shell that asks;
- design and its coverage check read the copy of the code from before the change once a run of the stage.

Measured on macOS against main after #2480 (1,903 execs, 2,538 processes, 483 / 275 a dispatch): execs 1,885
(`FORK_BUDGET` 1910 → 1892), processes 2,534 (`PROCESS_BUDGET` 2545 → 2541), one more dispatch 481 processes
and 275 execs (`DISPATCH_PROCS_BUDGET` 484 → 482, `DISPATCH_EXECS_BUDGET` 276 → 275), start-up 11 processes and
6 execs a plugin (`STARTUP_PROCS_PER_PLUGIN_BUDGET` 12 → 11, `STARTUP_EXECS_PER_PLUGIN_BUDGET` 7 → 6).

After ADR-070's amendment of 2026-11-07 (intake reads the issue's labels in its shell; design's check reads the
issue only when it judges the requirements), measured on macOS: execs 1,885 (`FORK_BUDGET` 1892 → 1888),
processes 2,534 (`PROCESS_BUDGET` 2541 → 2537), one more dispatch 481 processes (`DISPATCH_PROCS_BUDGET` 482 → 481).

After ADR-068's amendment of 2026-11-07 (a review lens writes each routed output with one jq, not two), measured
on macOS: execs 1,883 (`FORK_BUDGET` 1888 → 1886), processes 2,532 (`PROCESS_BUDGET` 2537 → 2535), one more
dispatch 479 processes and 273 execs (`DISPATCH_PROCS_BUDGET` 481 → 480, `DISPATCH_EXECS_BUDGET` 275 → 274).

After #2487 (the template's `retry:` is read by the shell, not with an awk on every dispatch), measured on macOS:
execs 1,874 (`FORK_BUDGET` 1886 → 1877), processes 2,523 (`PROCESS_BUDGET` 2535 → 2526), one more dispatch 478
processes and 272 execs (`DISPATCH_PROCS_BUDGET` 480 → 479, `DISPATCH_EXECS_BUDGET` 274 → 273).

After #2489 (a stop polls for a KILLed child to be gone, one `sleep` on the run's exit; the exit trap's `dirname`
is a parameter expansion), measured on macOS: execs 1,874 (`FORK_BUDGET` 1877 → 1876), processes 2,522
(`PROCESS_BUDGET` 2526 → 2525).

After #2491 (Previous work reads the state's stages and the input index in one `jq`, sorted by `jq`, where it ran
two `jq` and a `sort` on every dispatch), measured on macOS: execs 1,856 (`FORK_BUDGET` 1876 → 1859), processes
2,504 (`PROCESS_BUDGET` 2525 → 2507), one more dispatch 476 processes and 270 execs (`DISPATCH_PROCS_BUDGET`
479 → 477, `DISPATCH_EXECS_BUDGET` 273 → 271).

## Amendment 2026-11-20 (#2573) — §2 §6: each budget sits a small margin above its measure

The budgets had been set to the exact measure. Run to run the same tree measures a process or exec more or less (464–466 / 297–299 a dispatch, 1,850–1,852 execs in all; the start-up never moved), so the budget test failed now and then with no change.

- **Each budget is its last measure plus a small margin:** 2 for each per-dispatch budget (`DISPATCH_PROCS_BUDGET`, `DISPATCH_EXECS_BUDGET`), twice the observed noise; 5 for each of the run's totals (`FORK_BUDGET`, `PROCESS_BUDGET`); 1 for the start-up (`STARTUP_PROCS_BUDGET`, `STARTUP_EXECS_BUDGET`), which showed no noise. The margins are `BUDGET_MARGIN_DISPATCH`, `BUDGET_MARGIN_TOTAL` and `BUDGET_MARGIN_STARTUP` in `tests/e2e/fork-budget-test.sh`, and each budget is written as the measure plus its margin.
- **It still ratchets down (§2), and the test holds it:** a budget more than twice its margin above the run's measure (at least 2: the start-up, margin 1, has a tolerance of 2) fails the test, so a change that cuts cost must write the new measure, and slack cannot build up; a run at the low end of the noise stays within it.
- **Each traced run starts with no inherited discovery memo.** `scripts/run-tests.sh` shares one memo across a run (§3), and through it the four-lens run reused the walk the first run had made, so its extra cost read 17 processes and 4 execs a dispatch less than when the test was run on its own (448 / 295 against 465 / 298). The test unsets `ZBUILD_DISCOVERY_MEMO_DIR` for both runs, and the per-dispatch figure is the same however it is run.
- **The slack check runs on macOS only**, where the measures are written from; on Linux the counts are lower, and only the budgets are checked. A raise still needs an amendment; the margin is not raised to make a change fit.
- **The written measure is the middle of the observed range**, so a run at either end is within the budget and within the twice-the-margin the slack check allows.
- Measured on macOS, nine runs of one tree (#2573): 2,393–2,395 processes and 1,850–1,852 execs in all, 464–466 processes and 297–299 execs a dispatch, 428 processes and 232 execs at start-up. Budgets: `FORK_BUDGET` 1856, `PROCESS_BUDGET` 2399, `DISPATCH_PROCS_BUDGET` 467, `DISPATCH_EXECS_BUDGET` 300, `STARTUP_PROCS_BUDGET` 429, `STARTUP_EXECS_BUDGET` 233.


## Amendment 2026-11-20 (#2575) — §1 §2: a traced run measures the same in every context

Inside the full suite the mocked run measured 8 processes fewer in all and 8 fewer a dispatch than alone, and the SPEC-9 slack check failed. Two causes, both in the measuring, not the engine:

- **A process is its id and the time it first traced.** `fork_census_processes` counted distinct process ids. A busy suite starts so many processes that macOS wraps its ids within seconds (a run's ids wrapped about every 30 s under load), so a later process got an id an earlier one had used, and the two counted as one. The trace now names each process by its id and the time it first traced, kept per id in the process (`tests/lib/fork-census.sh`). A bash that replaces a process by `exec` keeps that process's name (exported with each traced line and adopted by the new bash when its id is the same): exec starts no process.
- **The same paths in every context.** macOS's own TMPDIR ends in `/`; the test runner's does not. The `T//…` paths missed the trunk memo, which is keyed by path, and cost 4 git calls. The test drops the trailing `/` and gives each traced run its own fresh TMPDIR.

The written measures move down by what the standalone runs over-counted: 2391 processes and 1848 execs in all; 465 and 298 a dispatch and 428 and 232 at start-up are unchanged.

## Amendment 2026-11-26 (#2615) — §5: the parts digest's fast path; §1: the census names a process once

- **§5: `zb_parts_digest_v` sums past `_ZB_DIGEST_SHELL_MAX` with one cksum**, over the very bytes a file holding the parts has, as `zb_digest_v` and `zb_file_digest_v` do. It had no limit: a 100 KB requirements file cost about 2 s, in tests and in real runs.
- **§1: the census's trace line sets the exported process name once, on the process's first traced line.** #2575 set it on every line; an exported variable set makes every later exec rebuild its environment, and the fork-budget test went 67 → 98 s on one machine. The counts are the same.

## Amendment 2026-11-27 — §5: one writer of text into markdown, escaped where it enters it

- **Text the shell writes into markdown goes through `scripts/lib/md-text.sh`, by the shell, no process.** CommonMark is the reference:
  - **Shown as written**, for what GitHub renders. `zb_md_text_v` (and `zb_md_line_v`, on one line) puts a backslash before every ASCII punctuation character. A zero-width space stops what is not markdown: an @ mentions no one, a # or a GH- (any case) before a digit links no issue, and `://` makes no link.
  - **Kept in shape**, for text also read as it is (a terminal, a model). `zb_md_inline_v` opens no code span (backticks). (A table-cell helper for text read raw, `zb_md_cell_v`, was retired on 2026-11-29: a table cell GitHub renders uses `zb_md_line_v`.)
  - **A fence the text cannot close**: `zb_md_fence_v` gives one backtick more than the text's longest run.
  - **Terminal escapes out**: `zb_ansi_strip_v`, for a short string. A whole captured output is still `sed`'s (`_stage_io_strip_ansi`), and so is a log file.
- **The callers:**
  - the unclear report's model text;
  - `artifact-render`'s inline, block and fence helpers (the fence picker gave four backticks to text that held four);
  - the event bus's value stripper;
  - `output-github-comment`'s findings table cells, through `zb_md_line_v` (2026-11-29: its own escaper missed `\` and left mentions and issue links live, and started three processes a cell; the five fields come from one `jq`, NUL-separated, a NUL inside a field dropped).

  `stage-io`'s width count, which nothing called, is gone. Each had its own rules and started `sed`, `tr` or `grep`.
- **Escaped where the text enters markdown, at the boundary.** The questions section is built once. The status comment, the completion comment and the PR description show it escaped for GitHub, and the end-of-run banner shows the model's words as they are (`zb_unclear_records_text_v`, `open_items_questions_text`; #2680: read from the stages' records).

## Amendment 2026-11-27 — §5: one JSON string writer and reader for the shell; git's names as it gives them

- **A JSON string the shell writes or reads goes through `scripts/lib/json-text.sh`**, by the shell, no process: `zb_json_str_v` writes one exactly as jq writes it; `zb_json_unescape_v` reads a string's body back, in one pass, every JSON escape (`\"` `\\` `\/` `\b` `\f` `\n` `\r` `\t` and `\uXXXX`, a surrogate pair as one character); `zb_json_strings_v` reads each string of an array; `ZB_JSON_STR_RE` finds a string in JSON text. jq stays the reference and the tool for anything bigger than a string. The five copies of the writer (the event bus, the router's permissions and tool hook, the judge, the stage answers) and the three partial readers (build's summary and its own findings, the unclear report) call it; each copy had its own gaps — control bytes as spaces, `\t` and `\u` not read, and escapes read in an order that turned a backslash before `n` into a space. `scripts/lib/lint-json-text.sh` (in `npm run lint`) fails a hand-written one: a `\u00XX` built by printf, a quote escaped or read back by replacement, the string-body regex; a line that is not JSON is marked `# json-text-ok: <reason>`.
- **The tool hook refuses every tool when it cannot load the library:** a guard fails closed.
- **A name git prints is read as git gives it with `-z`, never read back from its quoted output.** Build's summary takes each changed file's name and lines from one `git diff HEAD --numstat -z -M` (a rename is its new name), in place of reading names out of the diff's headers — which missed a rename from a name git quotes to one it does not — and four counting processes.

## Amendment 2026-11-27 (#2640) — §5: a record is read NUL-separated, never tab-separated

A jq `@tsv` record read with `IFS=$'\t' read` goes wrong two ways: jq's escapes are never read back (a backslash comes back doubled, a tab as `\t`), and an empty field disappears, since a tab is whitespace to `read`, so the fields after it shift — `measured<TAB><TAB>60` read the mutation floor as the score. The remaining readers — the mutation and coverage gates, the status comment's pages, build's round, the release notes and their coverage check, the deploy tests' helper, the call-limits test — now print each field followed by a NUL (`jq -j "…\u0000…"`) and read each with `IFS= read -r -d ''`. `scripts/lib/lint-json-text.sh` refuses a new `@tsv` read in engine code. The release-notes count reads the rows in the shell instead of piping them to `grep -c`.

## Amendment 2026-12-01 (#2674) — §5: the test-durations file lists only test files the suite runs

The pool's longest-first order (round 2, above) is only as good as `tests/test-durations.tsv`, and the file was rebuilt only by hand: it listed 15 deleted test files and missed 242, each of which started first, ahead of the known slow ones.

- **The file lists only test files the suite runs**: `tests/{unit,integration,e2e,golden}/*-test.sh` and every `*-test.sh` under a plugin's `tests/` folder, found on disk with `find` the way `scripts/run-tests.sh` finds them (an ignored file, or one inside a nested repository, is run, so it counts). `scripts/lib/lint-test-durations.sh` (in `npm run lint` and the CI lint job) fails a line for anything else (a file gone, or one the suite does not run), a line that is not `<seconds>TAB<path>` (seconds at most 8 digits: the runner sorts a file with no time at 999999999), a path listed twice and a file whose last line has no newline (the runner does not read it). It names every one, not only the first, after the fix (first, so a reader that keeps only the first lines still sees it). A test file with no line passes since #2684 (below): it starts first, the safe order, and the order cache learns its time.
- **`new` in place of the seconds**, which #2674 added for pipeline runs to write, was dropped by #2684: a missing line means the same, and the lint now fails `new` as malformed.
- **A change that deletes a test file removes its line** (the lint fails a stale one). The seed is rebuilt from time to time, from the order cache (`bash scripts/lib/test-durations.sh --from-cache`, #2684) or from a full run: `L="$(mktemp)"; ZBUILD_TEST_TIMING_FILE="$L" npm test; bash scripts/lib/test-durations.sh "$L"`. The runner only appends to the log, so the rebuild starts a new, empty one of its own: a log kept from an earlier run would bring a deleted file back, and a shared path could be emptied by another rebuild. `test-durations.sh` refuses a log that holds no test file of this tree (empty, missing, or another checkout's) and leaves the file as it was. Only the order is used, so the machine the times come from does not matter.

## Amendment 2026-12-01 (#2684) — §5: the harness keeps the test order itself, in a cache outside git

#2674's lint failed a test file with no line, and only a full run could add one. A zbuild pipeline run can do neither: the build stage never runs the full suite, and delivery opens a PR only on the commit the run tested, so a stage cannot write the file after testing. A run that added a test file failed the lint on every try. Every environment now learns the order from its own runs; only the order is used, and the right order depends on the machine.

- **After every run, `scripts/run-tests.sh` merges what it measured into an order cache outside the working tree** (`scripts/lib/test-order-cache.sh`). Each file run adds one line to the run's own log (`zb_test_order_note`, builtins only, a path made absolute with `.` and `..` resolved, so a file has one key wherever the run started); the top-level shell merges the log once, on exit (a tier's subshell runs no EXIT trap). A coverage run merges nothing: its times are its tracer's. The last time for a file wins and a file the run did not run keeps its time. A file gone from this tree stays, since another worktree sharing the cache may have it; `--from-cache` writes only this tree's files. The merge holds `<cache>.lock` with `flock` while it reads and replaces, so two runs ending at once both land (`flock` is required software; until #2688 enforces the list at start, a machine without it merges unlocked, as the engine's other locks do), and writes a temporary file beside the cache and moves it. Times are kept to the millisecond. Nothing in the tree changes. A merge that cannot make or write the cache says so on stderr (`test-order-cache: could not …`) and leaves no temporary file; a run whose cache cannot be written still passes, since only the order is lost.
- **The default cache is keyed by the repository's git directory**, under `$HOME/.cache/zbuild/test-order/` (never `XDG_CACHE_HOME`: a test's setup sandboxes `HOME`, so a run a test starts can never reach a developer's cache), so every worktree of a clone, and the test stage's copy (its `.git/commondir` names the clone's), shares one. A tree with no git, or a run with no `HOME`, has no cache and the run goes on (a test-stage copy without git would otherwise make a new file every run). The readable part is at most the path's last 80 characters, so the name fits any file system, and a checksum of the exact path ends the key, so different repositories never share a cache. It takes only files inside the repository. A run on any other test tree writes no cache unless `ZBUILD_TEST_ORDER_CACHE` names one (`off`: none), and every test file the runner runs sees `off`, so a run a test starts writes no cache unless the test names one.
- **The pool's order reads the cache, then the committed `tests/test-durations.tsv` (the seed for a fresh machine), and a file in neither starts first.** The sort reads the seconds in the C locale, so a comma-decimal locale orders the same. Each tier says on stderr how many files each source ordered: `order (<tier>): N from cache, M from seed, K new`.
- **`bash scripts/lib/test-durations.sh --from-cache`** writes the cache into the seed with no run needed: the cache's times over the seed's, a seed line the cache does not hold kept, only this tree's test files the suite runs, whole seconds, longest first. With no cache, or none of this tree's files in it, it fails and leaves the seed as it was.
- **CI keeps its own learned order.** The unit, integration and e2e jobs restore the newest cache of their OS and job (the folder the harness writes) and save the one they end with, whether or not a test failed, under a new key (an Actions cache key cannot be overwritten). Those jobs run the change's code, so their token may not write Actions: the workflow sets every job's token to read (`permissions: contents: read`), whatever the repository's default. A separate job, `prune-test-order-cache`, which checks out the default branch, runs no tests, runs whether or not a test job failed and is bounded to five minutes, deletes each OS-and-job's older entries on the ref, newest by date kept (`scripts/lib/test-order-cache-prune.sh`; the choice is `zb_test_order_prune_ids`). A token that may not list or delete (a fork's pull request) is a warning carrying GitHub's own reason, never a failed job. The ref reaches the script through the environment, never written into it.

## Amendment 2026-12-13 (#2737) — §2: the per-dispatch measure written at 408

The per-dispatch processes budget's written measure goes from 407 to 408 (`DISPATCH_PROCS_BUDGET`). Main measures 408 on the same machine, so the budget had been written at the low end of the noise; and the change adds work the user asked for: a lens and issue-acceptance now see the change (its `sees: [requirement, change]`) (ADR-077, amendment 2026-12-13), so when the run holds a change record a lens's message is made by its one jq where it had none to make (0–1 process a dispatch). The start-up budget goes down (304 → 302: the parallel group's code is gone); the totals stay as they were.

## Amendment 2026-12-14 (audit D2/D3) — §5: a stage's inputs handed on as a list; §2: budgets lowered

Hydrate now reads the issue and keeps its texts, and intake and design find them by content (ADR-077, the audit D2/D3 amendment): new work the user asked for, two more searches of a stage's earlier outputs. A search listed the input index's paths with a jq each time. The dispatch now hands the stage those paths, a line each in the index's order, beside the index (`ZBUILD_STAGE_INPUT_PATHS`, `_inputs_stage_env`, from the producer index the shell already holds), and a search lists them with no process (`_eo_candidates_v`). A stage run by hand, with an index but no list, reads the index with jq as before. The run costs less than before the new work: the written measures go to 408 → 404 processes and 272 → 268 execs a dispatch; the totals are as the audit D-2 amendment below gives them (1635 execs, 1970 processes written).

## Amendment 2026-12-14 (audit D-2, S14) — §2: ADR-078's per-dispatch raise, recorded

ADR-078 (#2736) raised the per-dispatch budgets from 401 to 407 processes and from 264 to 272 execs without an amendment here. Most of it is no new work: a lens runs as its persona, as each lens always did in the shipped templates, but the fixture's map elements had named none; the rest is reading a stage's file beside its manifest. Recorded now; the budgets only go down from here. This PR lowers the totals (processes 1979 → 1975, execs 1651 → 1640, measured).

## Amendment 2026-12-16 (#2743) — §5: a cleanup RETURN trap clears itself; §2: budgets lowered

A RETURN trap set in a function stays set after the function returns, so it fires again on every later return in its caller's frame. `locked_state_update`'s did, and splitting the runner's `main` into steps (ADR-076 §5) made each step's return run one more `rm`: 1638 → 1645 execs. A cleanup RETURN trap now ends with `trap - RETURN`, so it fires once, on its own function's return. That holds for every one in `core/`, `scripts/` and `plugins/`. The run costs 1614 execs, so the written measure is 1609 (start-up 174).

## Enforced by
- §5 §2 amendment 2026-12-16 (#2743: a cleanup RETURN trap clears itself; budgets lowered) → `tests/unit/return-trap-test.sh` RT1 (the scan sees a trap however its line ends or continues), RT2 (none left set under core/, scripts/, plugins/); `tests/integration/state-collision-guard-test.sh` (`cost: no RETURN trap is left in the caller`); `tests/e2e/fork-budget-test.sh` SPEC-4, SPEC-9 (the budgets as written)
- §2 amendment 2026-12-14 (audit D-2: ADR-078's raise recorded; totals lowered) → `tests/e2e/fork-budget-test.sh` SPEC-4, SPEC-7, SPEC-8 (the budgets as written)
- §5 §2 amendment 2026-12-14 (audit D2/D3: inputs handed on as a list; budgets lowered) → `tests/unit/stage-records-index-test.sh` RI7 (the list, in the index's order, read with no process); `tests/e2e/fork-budget-test.sh` SPEC-4, SPEC-7, SPEC-8, SPEC-9 (the budgets as written)
- §2 amendment 2026-12-13 (#2737: 408 a dispatch) → `tests/e2e/fork-budget-test.sh` SPEC-8, SPEC-9 (the budgets and their margins, as written)

- §5 amendment 2026-12-01 (#2684: the harness keeps the test order itself) → `tests/unit/test-order-cache-test.sh` Q1 (a run of a repository's own tests writes its default cache, in seconds, nothing in the tree changing; CI's timing path feeds it the same times), Q2 (the cache before the seed; a file in neither first), Q3 (the last time wins, others kept, a gone file kept; the default cache takes only the repository's files; two merges at once both land; replaced, never written in place, no temporary file left), Q4 (no cache for another tree, for `off`, or for a file outside the repository), Q5 (keyed by the git directory: worktrees and the test stage's copy share it; different repositories never share a key; no git, no cache), Q6 (each tier says where its order came from), Q7 (`--from-cache` reads the default cache, writes this tree's test files, the lint passes on it; with no cache it fails and leaves the seed), Q8 (unit, integration and e2e restore and save, without Actions write; a separate job on the default branch, running no tests, prunes), Q9 (the newest of each OS-and-job by date kept, the older named, no other ref or cache), Q10 (the prune deletes those; a token that may not list or delete is a warning), Q11 (a comma-decimal locale orders the same), Q12 (a merge that cannot write says so and leaves no temporary file; a very long path still gets a cache), Q13 (every test file the runner runs sees the cache off), Q14 (under `$HOME`, never `XDG_CACHE_HOME`; with `HOME` unset the run passes with no cache; a coverage run merges nothing; a run whose cache cannot be written passes, saying so; the note starts no process), Q10 also (GitHub's reason in the warning, for a failed list and a failed delete), Q4 also (`off` is not taken for a path; a relative path from outside, or one climbing out with `..`, is not cached; a `./` path has the file's one key), Q7 also (a seed line the cache lacks is kept; a cache with none of this tree's files fails), Q8 also (restore and save each name the harness's folder; saves and the prune run whatever failed; the ref arrives by env; no workflow-wide Actions write; every job's token set to read by the workflow), Q10 also (the prune script CI runs prunes the ref it is given), Q12 also (the readable part of the name is at most 80 characters); `tests/unit/lint-test-durations-test.sh` D2 (a test file with no line passes), D4 (a line for anything the suite does not run fails, each named), D14 (`new` is malformed)
- §5 amendment 2026-12-01 (#2674: the test-durations file lists only test files the suite runs) → `tests/unit/lint-test-durations-test.sh` D1 (the file a real rebuild makes passes: the runner writes the timing log, `test-durations.sh` the file), D2 (every line for a deleted file is named, with the fix), D3 (a line for a deleted file fails), D4 (a line for anything the suite does not run fails, each named), D5 (a line for a file the suite does not run fails), D6 (a line that is not `<seconds>TAB<path>` fails as such, and a repeated path, each by line number), D7 (no file fails), D8 (a folder that cannot be read fails the lint, with find's exit code, also when nothing was found before it), D9 (printed lines prefixed, no control character from a line), D10 (`npm run lint` and the CI lint job run it), D11 (the fix: `--from-cache`, or a full run that starts a new, empty timing log of its own), D12 (a line for a tier file named just `-test.sh` passes: the suite runs it), D13 (lines for an ignored test file and one in a nested repository pass), D15 (the fix is printed first), D16 (a CRLF line is malformed; find's own message is shown; a root that is missing or a file fails), D17 (an empty, missing or other checkout's timing log is refused and the file left as it was), D18 (seconds have at most 8 digits), D19 (a durations file that cannot be read fails, saying so), D20 (a last line with no newline fails)

- §5 amendment 2026-11-27 (#2640: records read NUL-separated) → `tests/unit/readout-gates-test.sh` [#2640/SPEC-4] (no score / no pct, as the test stage's writer gives them, read as none, the floor kept and named in the reason); `tests/integration/release-notes-coverage-test.sh` [#2640/SPEC-4] (a title's backslash shown once; an unlabelled issue listed and counted; the coverage check reads the same rows); `tests/unit/lint-json-text-test.sh` [#2640/SPEC-4] (an `@tsv` read refused, with or without a pipe before it, in a plugin too, saying what to use; a comment holding one passes)

- §5 amendment 2026-11-27 (one writer of text into markdown) → `tests/unit/md-text-test.sh` M1–M7 (every ASCII punctuation character escaped once, the rest as written; GitHub's mentions, issue links and autolinks stopped; one line; a fence the text cannot close; terminal escapes out; an inline span kept in shape; no process; M6 retired, the cell helper gone); `tests/unit/artifact-render-locale-safety-test.sh` T4 (the helpers and the fence run no program); `tests/unit/unclear-questions-shown-test.sh` Q2–Q9 (what GitHub shows; the banner as written, not escaped); `plugins/tool/output-github-comment/tests/output-test.sh` 13b (each field in its column, punctuation escaped, no live mention or issue link; no escaper of the plugin's own), 13c (a NUL in a field moves no column), 13d (a field that is not text is shown, and the table stays), 13e (one jq reads every row)
- §5 amendment 2026-11-27 (one JSON string writer and reader; git's names with -z) → `tests/unit/json-text-test.sh` J1 (written as jq writes it, jq the reference), J2 (read back from jq's or J1's, every escape, a surrogate pair), J3 (each string of an array whole), J4 (no process); `tests/unit/lint-json-text-test.sh` K1–K3; `tests/unit/call-hook-test.sh` G8 (a hook that cannot load its library refuses every tool); `plugins/agent/build/tests/build-step-answers-test.sh` BS26 (a rename either way, a tab in a name, with their lines); `tests/e2e/fork-budget-test.sh` (FORK_BUDGET 1813 and PROCESS_BUDGET 2258, each plus the margin: lowered)
- §5 §1 amendment 2026-11-26 (#2615) → `tests/unit/digest-parts-test.sh` DG1, DG2; `tests/unit/fork-census-test.sh` SPEC-8; `tests/e2e/fork-budget-test.sh` (the counts unchanged)

- §1 §2 amendment 2026-11-20 (#2575: the same measure in every context) → `tests/unit/fork-census-test.sh` SPEC-7 (a shell and its subshell are two processes, each named by more than its id; an exec into bash is still one); `tests/e2e/fork-budget-test.sh` SPEC-9 (no slack, measured alone and with the e2e tier's TMPDIR under load)

- §2 §6 amendment 2026-11-20 (#2573: a small margin above the measure) → `tests/e2e/fork-budget-test.sh` SPEC-9 (the totals' margin is above 0 and at most 5; the per-dispatch margin above the noise of 1 and at most 2; the start-up's is 1; on macOS no budget sits more than twice its margin, at least 2, above the measure, run directly or through `scripts/run-tests.sh`), SPEC-4, SPEC-7, SPEC-8 (each budget is the measure plus its margin)
- §5 amendment 2026-11-06 (#2476: an include checked only when it fails to load) → `tests/unit/route-missing-include-test.sh` SPEC-1–SPEC-6; `tests/e2e/fork-budget-test.sh` (the budgets above)
- §6 (2026-11-05, #2472: the cost in two parts, each with a budget and a floor) → `tests/e2e/fork-budget-test.sh` SPEC-8 (three more lenses are three more dispatches; the extra processes and execs a dispatch are within `DISPATCH_PROCS_BUDGET` and `DISPATCH_EXECS_BUDGET`; the start-up before the first dispatch is within `STARTUP_PROCS_BUDGET` and `STARTUP_EXECS_BUDGET` — per plugin until #2548; each floor is below its budget)
- §5 (amended 2026-11-02, #2456: an emit from a signal trap does not wait on its own lock) → `tests/unit/event-bus-trap-reentry-test.sh` T1, T2 (the trap's emit returns at once and is written), T3 (an ordinary emit still takes the lock); `tests/unit/event-bus-concurrency-test.sh` (short and long lines from twelve writers at once, every one whole: a line written with no lock lands inside a long one, #2677); `tests/unit/event-bus-emit-cost-test.sh` E1 (still no subshell or extra process)
- §1 → `tests/unit/fork-census-test.sh` SPEC-1, SPEC-2 (the canary counts one exec), SPEC-5 (a quoted value is not a command); `tests/e2e/fork-budget-test.sh` SPEC-2, SPEC-3, SPEC-4 (the total is within `FORK_BUDGET`)
- §1 (amended #2236, exempt waits) → `tests/unit/fork-census-test.sh` SPEC-6 (marked waits are listed apart and not counted); `tests/e2e/fork-budget-test.sh` SPEC-6 (the pool's poll sleep is listed as exempt)
- §2 → `tests/e2e/fork-budget-test.sh` SPEC-4 (`FORK_BUDGET` carries its ratchet history in the comment above it)
- §3, §4 → `tests/unit/manifest-index-test.sh` (fork counts, the parent fill); `tests/unit/yaml-get-cache-test.sh` SPEC-9 (one awk per prewarm)
- §5 (amended #1806, the event bus) → `tests/unit/event-bus-emit-cost-test.sh` E1 (one emit starts one `jq` and the lock, nothing per field), E2 (no `sed` for the mirror), E3 (UTC with real milliseconds whatever `ZBUILD_PLATFORM` says), E4 (the envelope is unchanged, and option-like values stay data)
- §1 (amended 2026-10-24, the census of any command) → `tests/unit/fork-census-test.sh` SPEC-1 (the census of a one-program script says 1 and names its line), SPEC-2 (the functions are callable after sourcing), SPEC-3 (the budget test uses this counter and keeps no copy)
- §4, §5 (amended 2026-10-24) → `tests/unit/manifest-graph-collect-memo-test.sh` SPEC-5 (a walk is one `awk`), SPEC-6 (a role lookup is one more `awk`, hit or miss); `tests/unit/manifest-validation-doc-fields-test.sh` SPEC-7 (the structural checks are one `awk`); `tests/unit/file-mode-kept-on-replace-test.sh` P6 (`atomic_write` starts no `dirname`, `tail` or `awk`); `tests/unit/run-status-render-time-test.sh` SPEC-6 (a row and the header are one `jq` each; a time starts no program)
- §3 (amended 2026-10-24, round 2: discovery across processes) → `tests/unit/discover-plugins-memo-test.sh` SPEC-4 (a cold lookup in a new subshell does not walk again), SPEC-5 (nor in a new process), SPEC-6 (an edited manifest re-walks and drops out), SPEC-7 (a changed plugin source re-walks), SPEC-8 (`discovery_cache_flush` and `ZBUILD_PLUGIN_DISCOVERY_CACHE=0` walk)
- §1 (amended 2026-10-24, round 2: the schedule) → `tests/unit/run-tests-schedule-test.sh` SPEC-1 (longest first, unrecorded first), SPEC-2/3 (pinned files in their own lane, one at a time), SPEC-4 (counts and FAIL lines in file order), SPEC-5 (file order without a durations file), SPEC-6 (the durations file is written from a timing log); `tests/unit/run-tests-tier-concurrency-test.sh` SPEC-4e (the default cap is 6); `tests/unit/ci-npm-script-parity-test.sh` SPEC-4 (shellcheck runs in parallel batches and a failing batch fails)
- §1, §2 (amended 2026-10-24, round 3: processes) → `tests/unit/fork-census-test.sh` SPEC-4 (subshells are counted as processes); `tests/e2e/fork-budget-test.sh` SPEC-7 (the mocked run's processes are within `PROCESS_BUDGET`)
- §3 (amended 2026-10-24, round 3) → `tests/unit/yaml-get-cache-test.sh` SPEC-12 (`yaml_get_v` matches `$(yaml_get)`), SPEC-13 (a miss fills the calling shell's cache); `tests/unit/output-paths-resolve-test.sh` SPEC-1/2; `tests/unit/run-status-render-time-test.sh` SPEC-6 (a row costs one process); `tests/unit/discover-plugins-memo-test.sh` SPEC-9 (a shared memo directory), SPEC-10 (a warm lookup costs one process); `tests/unit/manifest-graph-collect-memo-test.sh` SPEC-7 (no `cksum`, and a hit only under its own root); `tests/unit/run-tests-schedule-test.sh` SPEC-7 (one memo directory per run, removed after it)
- §5 (amended 2026-10-24, round 4: no SQLite mirror) → `tests/unit/event-bus-emit-cost-test.sh` E2 (an emit given a db path starts no `sqlite3`, takes one lock and writes no `events.db`); `tests/unit/core-event-bus-test.sh` (no `events.db` or its lock is written)
- §5 (amended 2026-10-25, round 5: per-stage chores read once) → `tests/unit/persist-secret-scan-cost-test.sh` C1 (a clean dir costs two greps), C2 (only a matching file is read on its own), C3 (the finding is unchanged); `tests/unit/attempt-archive-cost-test.sh` C1 (what one record starts), C2 (no `$( )` copies), C3 (changed/unchanged/new still right); `tests/unit/helpers-cost-test.sh` H1 (no repeat `mkdir`), H2 (`atomic_replace` starts `cp` and `mv` only), H3 (the copy keeps its mode); `tests/unit/event-bus-emit-cost-test.sh` E1 (no `jq` for a plain-ASCII emit), E6 (the line is byte for byte what `jq` writes); `tests/unit/router-manifest-budget-test.sh` SPEC-8b (one lookup, one `awk`); `tests/unit/requires-core-resolution-test.sh` SPEC-14 (one check strips and parses once)
- §5 (amended 2026-10-26, round 9) → `tests/unit/dispatch-work-cost-test.sh` P1/P2 (the Previous work block reads each stage's roles in its shell, each role's line in order), P3/P4 (the dispatch's result readers and rc helpers start no subshell and give main's answers), P5/P6 (a snapshot names its temp files and branch in its shell, with no `mktemp`; a goal's branch once a shell), P7 (a dispatch writes its input index, blocks, deny list and scratch dir in its shell), P8 (`validate_manifest`'s checks run in its shell and refuse what they refused), P9/P10 (`atomic_write` reads no umask in a child, and keeps modes and the umask), P11/P12 (the abort check, the disposition tests and the rules block start no subshell); `tests/unit/vacuous-call-guard-test.sh` SPEC-9/10 (the scan's work does not grow with its lines, and names what the `sed` named); `tests/unit/result-read-memo-test.sh` R6 (each post-dispatch block reads the result once); `tests/unit/nameref-local-clash-test.sh` N1/N2 (no call passes a `_v` function a name it declares local); `tests/e2e/fork-budget-test.sh` (FORK_BUDGET 1779, PROCESS_BUDGET 2401, DISPATCH_PROCS_BUDGET 440, DISPATCH_EXECS_BUDGET 240 — #2464, #2466, #2467, #2470, #2472, #2474, #2477, #2476, #2480, #2482, #2491 and #2507 lowered them); `tests/unit/private-paths-test.sh` (#2507: the private paths read by the shell are the list they were); `tests/unit/merge-base-default-branch-test.sh` MB-10 (#2482: the change bundle read with no subshell is the same bundle); `tests/unit/requires-core-resolution-test.sh` (#2482: the sourced-file check by the shell reads what the grep read); `tests/unit/attempt-archive-cost-test.sh` C1 (#2477: an attempt's fingerprint is one cksum, its archive one cp); `tests/unit/dispatch-work-cost-test.sh` P13 (#2466: `validate_manifest` and the requires.core reader run no awk, and read what they read)
- §5 (amended 2026-10-25, round 8) → `tests/unit/shell-work-cost-test.sh` W1 (an index lookup does the same work for 6 manifests as for 80), W2/W3 (a stage's manifest is found in the caller's shell, and its callers never use the `$( )` form), W4/W5 (one read of a template gives every stage's limit, filled by load_template, each as the old reader gave it), W6/W7 (an event's work is linear in its keys; a repeated key keeps its first place and last value), W8 (the per-dispatch helpers start no subshell); `tests/unit/run-tests-tier-concurrency-test.sh` SPEC-4b (the e2e tier gets the full worker count); `tests/e2e/fork-budget-test.sh` (PROCESS_BUDGET 3680)
- §5 (amended 2026-10-25, round 7) → `tests/unit/output-check-memo-test.sh` M1–M7 (a passed output is not parsed again; broken in place at once, replaced, emptied or still damaged, it is caught); `tests/unit/result-read-memo-test.sh` R1–R6 (one parse for the six readers, a rewrite or a break seen at once, the build kind from the same parse, the runner reads first); `tests/unit/clock-dirname-cost-test.sh` T1–T6 (no `date` in the state writers, history row or stage-io records; no `dirname` when a library loads or in the per-round helpers; a bare-name load still finds its siblings); `tests/unit/manifest-line-readers-test.sh` Q1 (eight readers match the old awk over every manifest and template plus an edge set), Q2 (they start nothing); `tests/unit/core-event-bus-test.sh` (an emit that cannot open its lock or file never ends a `set -e` caller); `tests/e2e/fork-budget-test.sh` (FORK_BUDGET 2250, PROCESS_BUDGET 4840)
- §3, §5 (amended 2026-10-25, round 6) → `tests/unit/manifest-index-test.sh` SPEC-5 (`a//b` and `a/b` are one key for the index, the input-resolve maps, `yaml_get`, `yaml_get_v` and a flush); `tests/unit/stage-dispatch-cost-test.sh` D1/D2 (what the write boundary starts), D3 (a non-writer's change is still refused), D4 (a repeat producer-index call starts nothing), D5 (a memo hit starts nothing), D6 (the id reader matches awk); `tests/unit/manifest-output-readers-test.sh` R1 (the outputs readers start nothing), R2 (they match the awk readers on every manifest and a corpus); `tests/unit/manifest-index-test.sh` SPEC-9 (a symlinked plugin dir is indexed); `tests/unit/run-constant-lookups-cost-test.sh` L1–L5 (the trunk, git dir and stage limit once per shell); `tests/unit/stage-housekeeping-cost-test.sh` K1–K4, K6–K11 (what each per-dispatch helper starts, K10 `zb_dirname_v` == `dirname`; K5 went with the roles, ADR-078)
- §5 (amended 2026-10-24, round 4: only needed calls) → `tests/unit/atomic-write-cost-test.sh` W1 (replacing a file starts one stat and mv, the payload copied by the shell byte for byte, a NUL included), W2 (a `.bak` only with `--bak`), W3 (modes kept), W4 (a write that cannot start refuses and drains stdin); `tests/integration/state-collision-guard-test.sh` "cost" (one guarded update: no dirname or date, two jqs, and mktemp and cp only for the `.bak`)
