# Pipeline & Stages

When you give zBuild an issue, it runs a **pipeline**: a fixed series of jobs that turns the issue into a finished change. Each job is a **stage** — "list the requirements", "write the tests", "write the code", "run the tests". A **template** is the file that says which stages a run has and in what order.

You do not need the internals to use zBuild. Read from the top; the detail grows as you go down.

## A run from the outside

```bash
zbuild pipeline start --issue 42
zbuild --attach <run_id>      # watch it, in a second terminal
```

The issue gets a status comment that zBuild keeps up to date while it works. When the run ends, the change is merged, or a pull request is open, or the comment says what is left and why.

## The `simple` template (the default)

```
hydrate
delivery_loop  (up to 4 rounds)
  intake
  build_test_cycle  (up to 3 rounds)
    design → test-author → build → test → issue-acceptance
  review_lenses  (8 lenses at once)
pr
always, at the end: release, persist
```

What each stage does:

- **hydrate** — brings back this issue's earlier work and reads the issue's text.
- **intake** — turns the issue into a list of requirements, and asks a question when the issue is unclear.
- **design** — writes a design: the parts of the change, each tied to the requirements it meets.
- **test-author** — writes the tests for the design, before any code exists.
- **build** — writes the code that makes those tests pass.
- **test** — runs the test suite and checks each test really tests its requirement.
- **issue-acceptance** — checks the finished change against the issue itself.
- **the eight lenses** — correctness, performance, red-team, rules, scope, security, sre and tests: each reviews the change from one angle.
- **pr** — merges the change when the merge policy allows, or opens its pull request.
- **release** and **persist** — run on every exit: free what the run holds, and save its work for next time.

## Records and findings

Every statement a stage makes is a **record**: a requirement, a design part, a test, a change. A problem one stage finds with another's work is a **finding**, meant for the stage that can fix it. A **loop** goes round again while something open waits on one of its stages, and ends when nothing does. A stage with nothing waiting on it is skipped that round — except a map's stages, a loop inside a loop, a stage that keeps no records, and a stage whose last try broke, which always run (ADR-021 §2).

The run succeeds when every record is done: every stage that should have a say on it has stated it holds, and no finding about it is open.

## Where a run keeps its files

Every run writes its events and outputs in its own folder, `~/.zbuild/repos/<owner>/<repo>/issues/<issue>/runs/<run_id>/`; `~/.zbuild/state/latest` points to the newest. A run that was cut off can be resumed (see [[Troubleshooting]]).

---

## Advanced — how the engine runs a template (newcomers can skip)

### Loops and maps

A loop (`type: cycle`) runs its stages round after round, up to `max_iterations`. Out of rounds with something still waiting, `on_max` decides: `halt` ends the run, `continue` lets it go on. An inner loop starts again at round 1 on each outer round. A map (`type: map`) runs the stages it lists at once. See [[mechanics/cycle]], [[mechanics/map]] and [[mechanics/convergence]].

### When a stage has failed

A stage failed when it broke (did not finish, or its output could not be used) or when something open still waits on it after its turn. Its own pass or fail is shown to people but never decides what runs next. `requires:` names stages that must not have failed; `requires: all` also needs nothing open in the run. `stop_run_on_fail` names loop members whose failing ends the run.

### Retries

The engine runs a try again — up to the stage's `retry:` (1 when unset) — when it broke for a reason worth retrying (timed out, out of turns, unusable, interrupted, throttled), or when it finished with something still waiting on it. A try runs again only when it made progress, except an interrupted or throttled try, a first unusable try, and a try whose repository writes the engine put back (ADR-021 §4). The next try is shown its open findings with every answer to them.

### Answering a question

A person answers by editing the issue's body. On the next run, hydrate compares the issue's text with what it read before, and intake judges again each requirement whose words changed.

The rules are in ADR-021 (runs), ADR-068 (findings) and ADR-077 (records).
