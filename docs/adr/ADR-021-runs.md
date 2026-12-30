# ADR-021 — Runs: loops, maps, retries, stopping and running again

**Status:** Live
**Design:** Engine → Runs: loops, maps, retries, resume

How the engine runs a template. It decides what happens next from the records alone, never from a stage's verdict or its own words.

## Decision

### §1 — Loops and maps

- A **loop** (`type: cycle`) runs its stages round after round, up to `max_iterations`. It ends when nothing open waits on a stage in it: no open finding meant for one of its stages, and no record waiting for one of its stages to state its status. A record that waits only on stages outside the loop does not keep it going; the run's end lists it. A loop has no exit condition of its own.
- Out of rounds with something still waiting, the loop is `unconverged`, naming what waits; `on_max` says what happens next (`halt` ends the run, `continue` goes on).
- A round that leaves the next one the same input ends the loop `unconverged`, `no_progress` (§4), on any round, the last one too.
- Each outer round runs an inner loop again from round 1. An inner loop named in `stop_run_on_fail` that runs out of rounds on a round a member ended for an earlier member (`ends_round`) does not end the run while the outer loop has rounds: the outer loop goes round (`cycle.round.ended_early`). One that ran out of tries still ends it.
- A loop writes what happened to `artifacts/<loop>-summary.md` after every round.
- A template's loops run as loops by themselves (`cycle.auto_enabled`); `ZBUILD_CYCLES_ENABLED=0` runs them once each, in order, and the run says so (`cycle.disabled reason=env_override`, and a warning naming the template).
- A **map** (`type: map`) runs the stages it lists at once, each as itself, up to `max_parallel`. What the template sets on a map it sets on each stage it lists.
- Neither a loop nor a map owns records. Stages at once are always a map; there is no other parallel construct.

### §2 — When a stage inside a loop runs

A plain stage inside a loop runs only when something waits on it: an open finding meant for it or its own finding answered; a record of a kind it sees waiting for its status; a record of its own left waiting on itself. Otherwise it is skipped, with no model call, and the engine says so (`cycle.member.skipped`, a status row, a line in the round's summary). Never skipped: a map's stages, a loop inside a loop, a stage that keeps no records, a stage whose records cannot be read, the stage `--from-stage` names in the round it enters, a stage whose last try broke. A skipped stage counts as not failed.

### §3 — The one rule for failed

A stage failed when it broke (it did not finish, or its output could not be used), or when something open still waits on it after its turn. Its own pass or fail is never read. The rule decides `requires:` (met when the stage did not fail; `requires: all` also needs nothing open; a stage it names must run before it, outside any map, or the template is refused at load; an unmet `requires:` on a loop member ends the round, `cycle.member.not_run`, and a loop out of rounds or out of progress (§4) that way ends `not_run:<member>:<requirement>`; a stage whose requirements were met is told so, `ZBUILD_STAGE_REQUIRES_MET=yes`, and pr-delivery merges only then), a stage outside any loop (the run ends `stage_failed:<word>` or `stage_open:<stage>`; `blocking: false` opts out), `stop_run_on_fail` (a member it names that failed ends the run), a map (the run stops only when a stage in it did not finish; the group reads failed by this rule, ADR-064 §3), a loop's round (a member that broke waits on itself), and `stops_run` (`person_needed:<stage>`). `ends_round` ends the round whatever the member judged. The run succeeds when every record is done; otherwise it fails, listing what is open and which stage each waits on.

### §4 — Retries

The engine owns every retry, bounded by the stage's `retry:` in the template (default 1). A try runs again when it broke with a retry word (timed out, out of turns, unusable, interrupted, throttled), or when it finished and something still waits on it — either way only when the try made progress: for a stage that writes the repository, its tracked files or its records changed; for any other, a declared output other than its summary and result changed. Records change by what they say: a record made, moved, reworded or given a field (not one its kind measures again on every run), or an answer word given or changed. An answer said again with the same word, in other words or on a later try, is no change, nor is what a check notes on its finding on reading that answer. A try `interrupted` or `throttled`, a first try that was `unusable`, and a try whose repository writes the engine put back are run again without it. The next try is shown its open findings with every answer to them. A try not run again because it made no progress is said: `stage.retry.refused`. A round of a loop that ends with the records saying what they said, and the repository at the commit it was at, when the round before it ended gives the next round the same input: the loop stops there, `no_progress`, and the run says "no progress: same input, same result". What a record says is its kind, state, words, fields and each stage's current status on it, and whom it waits on; a field its kind measures again on every run (a finding's failure, ADR-077 §2) is no input, nor is a log a stage writes. Every round is judged so, a round in which a member broke too; the turn limits the engine raised for the next round (ADR-003 §5) are part of its input, so a member out of turns given more is a new input. An inner loop's first round is judged against its last round in the outer round before. A loop that stops so on a round a member was held back ends as §3 says.

### §5 — Limits and stopping

- Each stage runs under the time limit the template gives it (900 s when unset); the engine stops it cleanly when the limit passes, after the same grace a model call gets. A model call is told its time is up when its limit passes and is killed a grace later (`ZBUILD_CALL_GRACE_S`, 300 s).
- A run has a wall-clock limit; when it is reached the watchdog stops what the runner started, the run ends `timed_out`, and the always-run stages still run.
- A signal ends the running stage, and every stage still writes its result. An abort is recorded once, as a word (`sigint`, `sigterm`, `cycle_abort`, `llm_unavailable`, `llm_rate_limited`, `scope_too_large`, `timed_out`, `github_login_rejected`, and `stage_stopped:<stage>:<reason>` when a stage stopped the run); the first recorded wins, and the run's status follows from it: `sigint`, `sigterm` and `cycle_abort` make it `interrupted`, `timed_out` makes it `timed_out`, and the others make it `aborted`. Before every stage and loop member the engine checks for an abort and runs nothing more once one is recorded. A stage's stop reason leaves the machine, so it is cleaned first (credentials masked, private paths taken out, at most 300 characters), and one that cannot be cleaned is not shown. The run says "the model could not be reached" only when a model call failed. No exit code carries an abort.
- Always-run stages (`release`, then `persist`) run on every exit path, after the flow ends.

### §6 — Running an issue again

- **Resume** carries on the same run: by itself for a run that was cut off (interrupted, or in progress and less than a day old); only when asked for one aborted or timed out (`--resume`, `--force`). Its outputs are put back from the issue's state branch before the first stage runs; a stage or loop it finished is not run again (its output must be there, or the run stops); a loop carries on at its round. The run it carries on is found through `latest` only in the run's own issue or goal folder of this repository (issue numbers are per repository, and every goal run's issue is 0); a start naming neither issue nor goal carries on this repository's latest run. A run is found by its id among this repository's runs.
- **`--from-stage <stage>`** starts at that stage; every stage before it must have its output, and every loop it enters starts at round 1.
- **A new run** (after a run that ended) has its own run id and runs every stage again, each shown every earlier stage's latest output whichever run wrote it, so records, open findings and answers carry on.
- **`--no-resume`** starts a new run from nothing: hydrate puts no earlier output back (it still adopts the state branch's history, so the next snapshot extends it), and stale event files are cleared.
- A start-up refusal emits `pipeline.preflight.fail` and writes a `preflight_failed` result, never over a state file that holds a run; such a run is not resumable.
- Either way a record done in an earlier run stays done until it changes.

### §7 — Earlier work is kept in git

An issue's outputs are kept on its state branch, `zbuild/state/issue-<N>`, never merged to main. hydrate puts them back at the start of a run (git wins over the folder), first dropping what belonged only to the run that wrote them (hand-offs, the acceptance check's logs); persist snapshots and pushes them on every exit path. A snapshot is taken at each stage's end with git plumbing, never touching the working tree or the index; one identical to the last is no snapshot. Program output the run keeps is masked as it is written (ADR-004 §6). Before a file is staged the engine's own secrets in it are replaced by `<secret>`; any other credential refuses the push. A run with a named work branch also pushes its state after each stage, and its code only when HEAD has commits past `ZBUILD_RUN_START_COMMIT`. A records file restored loses only records of kinds its stage no longer creates; its counters stay.

### §8 — How a person answers

By editing the issue's body; only the title and body are read, never a comment. At the start of every run hydrate sets the issue's text against its issue-text records (a changed part is a new record, the old one superseded), intake moves each requirement whose words are gone to rejudge, and that wakes intake. With no edit, a finding that stopped the last run stops this one the same way.

## Why

Deciding from records alone makes a run's next step the same whoever judged what, and lets a run carry on exactly from where any earlier run stopped.

## Enforced by

- §1 → `tests/integration/cycles-switch-test.sh`; `tests/unit/engine-combines-loop-test.sh`; `tests/integration/stop-run-on-fail-test.sh` R9, R10; `tests/integration/loop-ends-by-records-test.sh`; `tests/integration/nested-loop-rounds-test.sh`; `tests/integration/runner-cycle-on-max-halt-test.sh`; `tests/integration/cycle-map-member-test.sh`; `tests/integration/loop-ends-by-records-test.sh` LR11; `tests/integration/loop-ends-by-records-test.sh` LR14
- §2 → `tests/unit/loop-waits-test.sh`; `tests/integration/loop-member-waits-test.sh`
- §3 → `tests/unit/stage-failed-test.sh`; `tests/unit/stage-requires-test.sh`; `tests/integration/stop-run-on-fail-test.sh`; `tests/integration/cycle-member-ends-round-test.sh`; `tests/integration/cycle-member-requires-test.sh`; `tests/unit/run-outcome-by-records-test.sh`; `tests/integration/map-members-reported-test.sh`
- §4 → `tests/unit/stage-retry-test.sh`; `tests/unit/attempt-progress-test.sh` P17, P18; `tests/unit/retry-own-outcome-test.sh`; `tests/integration/loop-ends-by-records-test.sh` LR11, LR12, LR13; `tests/unit/cycle-g2-timeout-abandon-test.sh` T2; `tests/integration/cycle-member-requires-test.sh`; `plugins/tool/test/tests/records-unit-test.sh` R3; `plugins/tool/pr-delivery/tests/pr-open-unsettled-test.sh` U7; `tests/unit/loop-waits-test.sh` LW19; `tests/integration/loop-ends-by-records-test.sh` LR15; `tests/integration/loop-ends-by-records-test.sh` LR3; `plugins/tool/pr-delivery/tests/pr-open-unsettled-test.sh` U8; `tests/integration/loop-ends-by-records-test.sh` LR16; `tests/unit/loop-waits-test.sh` LW21; `tests/integration/loop-ends-by-records-test.sh` LR17; `tests/unit/attempt-progress-test.sh` P19; `tests/integration/loop-ends-by-records-test.sh` LR14, LR18; `tests/unit/cycle-g3-maxturns-escalation-test.sh` T6
- §5 → `tests/integration/stage-time-limit-test.sh`; `tests/unit/stage-stop-on-signal-test.sh`; `tests/unit/runner-cycle-rc-action-mapping-test.sh`; `tests/unit/dispatch-rc-guard-test.sh`; `tests/integration/stage-stop-names-cause-test.sh`; `tests/integration/router-loop-rate-limit-test.sh` R2; `tests/unit/call-time-up-hook-test.sh`; `tests/unit/call-hook-test.sh` G9; `tests/integration/run-timed-out-test.sh`; `tests/unit/run-limit-precedence-test.sh`; `tests/unit/run-watchdog-clean-exit-test.sh`; `tests/integration/resume-after-run-timeout-test.sh`; `tests/unit/abort-propagation-test.sh`; `tests/integration/sigterm-aborts-pipeline-test.sh`; `tests/integration/full-pipeline-sigint-test.sh`
- §6 → `tests/integration/resume-loop-state-test.sh`; `tests/integration/resume-rehydrate-test.sh`; `tests/integration/resume-entry-points-test.sh` DSENTR-1; `tests/integration/resume-fresh-run-test.sh` DSFRSH-2; `tests/integration/from-stage-in-cycle-test.sh`; `tests/unit/resume-default-test.sh`; `tests/integration/startup-refusals-test.sh`; `tests/integration/per-run-state-isolation-test.sh`; `tests/integration/resume-issue-run-lookup-test.sh` (an issue's run, by id and by the latest link)
- §7 → `tests/unit/prior-work-reuse-contract-test.sh`; `tests/unit/hydrate-stage-test.sh`; `tests/unit/artifact-persist-test.sh`; `tests/unit/stage-work-saved-test.sh`; `tests/unit/persist-secret-mask-test.sh`; `tests/unit/restore-outdated-records-test.sh`; `tests/unit/kept-output-masked-test.sh` KO2
- §8 → `tests/unit/hydrate-issue-texts-test.sh`; `tests/unit/intake-reads-hydrate-texts-test.sh`
