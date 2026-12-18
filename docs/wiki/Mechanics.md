# Mechanics reference

A **mechanic** is one rule the engine follows when it runs a pipeline — "run these stages in order", "go round again while something is open", "every prompt sent to a model is redacted first". Look here to see *why* a run behaved as it did, or to pick the right building block for a template.

Each mechanic has its own page.

## Building blocks of a template

| Mechanic | What it does |
|---|---|
| [[mechanics/leaf]] | Runs one stage. |
| [[mechanics/sequence]] | Runs stages in order. |
| [[mechanics/cycle]] | A loop: runs its stages round after round until nothing open waits on them, up to a number of rounds. |
| [[mechanics/map]] | Runs the stages it lists at once (the review lenses). |

## How a run decides what comes next

| Mechanic | What it does |
|---|---|
| [[mechanics/convergence]] | A loop ends when nothing open waits on a stage in it; `on_max` says what happens when it runs out of rounds. |
| [[mechanics/finding-answers]] | A problem is a finding, meant for the stage that can fix it; that stage answers it on the record (ADR-068). |
| [[mechanics/aggregators]] | How the engine sums up a group of stages, naming each one that did not pass. |
| [[mechanics/gates]] | How a stage's outcome is shown: pass, fail, or how it failed to finish. |

## What every run relies on

| Mechanic | What it does |
|---|---|
| [[mechanics/redaction-chokepoint]] | The one path every prompt sent to a model passes through (ADR-004). |
| [[mechanics/router-models-as-data]] | Picks a model by tier from `config/models.json`; no model is named in code (ADR-003). |
| [[mechanics/admission-gate]] | Checks a run may start before anything runs. |
| [[mechanics/scope-governance]] | What a stage may read and change (ADR-069). |
| [[mechanics/write-boundary]] | The places a stage may write, checked after it runs (ADR-058). |
| [[mechanics/state-and-resume]] | Crash-safe state; a run carries on where it stopped (ADR-021). |
| [[mechanics/event-bus]] | Every action is an event in `events.jsonl`. |
| [[mechanics/stage-io]] | What each stage printed, captured per stage (ADR-015). |
| [[mechanics/vision-document]] | The repository's vision, `.zbuild/vision.md` (ADR-049). |
