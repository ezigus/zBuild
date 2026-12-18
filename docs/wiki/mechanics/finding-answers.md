# finding-answers

Every finding is recorded as a record, and the stage whose kind the fix names answers it on that record, so a problem raised by one stage is closed by the stage that can actually fix it.

## How to use

Nothing to invoke: the engine applies this mechanic on its own. A stage that finds a problem writes it as a finding record in its one output file. The engine hands that record to the later stage whose kind the fix names, and that stage answers it on the same record. Stages declare no inputs; each is given the latest output of every stage that has run, its own included (ADR-067).

A stage that creates records and wants its own kinds read back declares them in its manifest (`creates`). The engine then lists that stage's output file in the index as a records file.

## Reference

- **Defined in:** `core/pipeline/input-resolve.sh`
- **Index:** `${state_dir}/stage-inputs/<stage>.json`, written by `_inputs_resolve_stage` for each stage before it runs. It has the form `{"schema_version": 2, "stage": "build", "inputs": {"design": "/abs/design.md", "lens_result": ["/a.json", "/b.json"]}}`.
- **Contents:** every output id in the flow whose file exists, the stage's own included. A `map` producer's id lists the paths of its members.
- **Order:** nearest stage first, so a reader's first match is the latest word.
- **Latest only:** the live file is listed, whichever try or run wrote it. A file that is empty or holds JSON that does not parse is left out, and the omission is announced.
- **Records files:** an output of type `stage-output.json@1` from a stage that creates a record kind is listed as a records file.
- **Readers:** each stage's readers (of its records, keyed by each kind it creates, and of its results, keyed by each name it provides) are handed on by the dispatch. The first stage to declare a key keeps it.
- **Bounds:** the summary cap is `ZBUILD_SUMMARY_MAX_BYTES` (default 8192) and the error-output cap is `ZBUILD_ERRORS_MAX_BYTES` (default 4096).
- **Stage id:** it must match `^[a-zA-Z0-9][a-zA-Z0-9_-]*$`, because it is used in a file path.

## Advanced

_Newcomers can skip this section._

- **Producer index:** `_inputs_build_producer_index` keys by output id, which is legal because ADR-067 §5 requires each output id to be claimed by exactly one stage per resolved flow (`OUTPUT_DUP`). It is memoized on plugins root, stages root, state dir and flow, because it costs a manifest read per stage.
- **Delivery runs:** when `ZBUILD_RECORDS_TEMPLATE` is set, a delivery run reads the records of the run that built the change. That template's stages come first, then the run's own (#2680).
- **Flow source:** the flow comes from `_TPL_STAGES`, or from `ZBUILD_INPUTS_FLOW` for the `map:` dispatch arm, which runs a standalone script that cannot see the array.
- **Process budget:** the index is built in the dispatching shell with no subshell per output (ADR-065, #2556).
- **One output file per stage:** a stage's records and its verdict share one file, the verdict first (ADR-054, ADR-077, #2754).
- **Governing ADRs:** ADR-067 (what a stage is shown), ADR-068, ADR-077 (records), ADR-054 (stages and plugins), ADR-021 (prompt bounds).

_See docs/DOC-STYLE.md for the full prose standard._
