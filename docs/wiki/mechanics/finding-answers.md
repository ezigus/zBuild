# finding-answers

When one step of a zBuild pipeline finds a problem, it writes the problem down as a record, and the step that the proposed fix points to answers on that same record. This helps anyone running a pipeline see each problem next to the response it received.

## How to use

There is nothing to invoke, because the engine applies this mechanic on its own. A stage (one step of the pipeline) that finds a problem writes it as a finding record in its one output file. The finding's fix names a kind, and the stage of that kind answers the finding on the same record.

Stages declare no inputs. Each one is given the latest output of every stage that has run, its own included.

A stage that creates records declares their kinds under `creates` in its manifest. The engine then treats that stage's output file as a records file.

## Reference

- **Defined in:** `core/pipeline/input-resolve.sh`
- **Index:** `${state_dir}/stage-inputs/<stage>.json`, written by `_inputs_resolve_stage` for each stage before it runs. It has the form `{"schema_version": 2, "stage": "build", "inputs": {"design": "/abs/design.md", "lens_result": ["/a.json", "/b.json"]}}`.
- **Contents:** every output id in the flow whose file exists, the stage's own included. A `map` producer's id lists the paths of its members.
- **Order:** nearest stage first, so a reader's first match is the latest word.
- **Latest only:** the live file is listed, whichever try or run wrote it. A file that is empty or holds JSON that does not parse is left out, and the omission is announced.
- **Records files:** an output of type `stage-output.json@1` from a stage that creates a record kind is listed as a records file.
- **Readers:** the dispatch hands on each stage's readers. Readers of its records are keyed by each kind it creates, except the shared finding kind. Readers of its results are keyed by each name it provides. The first stage to declare a key keeps it.
- **Bounds:** the summary cap is `ZBUILD_SUMMARY_MAX_BYTES` (default 8192) and the error-output cap is `ZBUILD_ERRORS_MAX_BYTES` (default 4096).
- **Stage id:** it must match `^[a-zA-Z0-9][a-zA-Z0-9_-]*$`, because it is used in a file path.

## Advanced

_Newcomers can skip this section._

- **Producer index:** `_inputs_build_producer_index` keys by output id. This works because ADR-067 §5 requires each output id to be claimed by exactly one stage per resolved flow (`OUTPUT_DUP`). The index is memoized on plugins root, stages root, state dir and flow, to avoid scanning the manifests again within one dispatch.
- **Delivery runs:** when `ZBUILD_RECORDS_TEMPLATE` is set, a delivery run reads the records of the run that built the change. That template's stages come first, then the run's own (#2680).
- **Flow source:** the flow comes from `_TPL_STAGES`, or from `ZBUILD_INPUTS_FLOW` for the `map:` dispatch arm, which runs a standalone script that cannot see the array.
- **Process budget:** the index is built in the dispatching shell with no subshell per output (ADR-065, #2556).
- **One output file per stage:** a stage's records and its verdict share one file, the verdict first (ADR-054, ADR-077, #2754).
- **Governing ADRs:** ADR-067 (what a stage is shown), ADR-068 and ADR-077 (records and answers), ADR-054 (stages and plugins), ADR-021 (prompt bounds).

_See docs/DOC-STYLE.md for the full prose standard._
