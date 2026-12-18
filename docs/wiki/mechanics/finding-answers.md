# finding-answers

In plain terms: every problem a stage finds is a record with an id, and the stage that can fix it answers it on that record — fixed, wrong, or not mine, saying why. The pipeline keeps nothing but each step's records and results.

Every finding is a record; the stage whose kind its fix names answers it on that record. (ADR-068, ADR-077)

- **What it does:** a stage raises each finding as a record in its own records file, its `fix` naming the kind that must change. The stage that keeps that kind sees it and answers it under its id in its own records: `fixed`, `wrong` (it does not hold), or `not-mine` (it holds, but needs another kind's change, named on its `fix:` line). Only the stage that raised it closes it.
- **No record beside the outputs:** the engine passes each stage's output forward and keeps nothing else. A check that runs again lists its findings afresh; a finding it does not list again is closed. A loop goes round until its exit condition passes or its rounds run out (ADR-067 §1, amended 2026-10-11).
- **What is still open** when a run ends is read from the checks' latest results ([[mechanics/convergence]]).
- **No backward jumps:** nested loops replace `route_back` and fault classes (ADR-021 and ADR-068, both superseded).

See [[mechanics/cycle]], [[mechanics/convergence]].
