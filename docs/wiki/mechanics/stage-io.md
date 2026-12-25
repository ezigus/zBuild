# stage-io

stage-io is the part of zBuild that shows what each stage was given and what it produced, so that anyone running a pipeline can follow each step and inspect it later. It prints these as INPUT and OUTPUT banners and can save a record of each exchange.

## How to use

You don't call stage-io yourself; the engine does when a stage runs. To turn it on for a stage, declare `io.destinations` on that stage in the pipeline template, using the destinations listed under Reference. A stage with no destinations produces no banners, files or events from the capture.

Banners go to stderr by default. To send them somewhere else, open a file descriptor and name it in `ZBUILD_STAGE_IO_FD` in the shell you start the pipeline from:

```bash
exec 4>stage-banners.log
export ZBUILD_STAGE_IO_FD=4
```

## Reference

- **Defined in:** `core/output/stage-io.sh`
- **Banners:** `stage_io_begin` shows the INPUT banner (stage, kind, sequence label and the start of the input). The matching `stage_io_end` call completes the exchange with its output. Banner headings carry a `HH:MM:SS UTC` time stamp.
- **Persona:** the mechanic also covers a per-stage `persona:` field.
- **Kinds:** `stage_io_begin` accepts `llm`, `command` and `computed`. The first version of the capture was scoped to `llm`, the model router's call site. A further kind, `cycle`, is terminal output only and is never written to disk.
- **Sequence:** `stage_io_begin` reserves the next sequence number for the stage and prints it, so the caller can pass it to `stage_io_end`. Cycle members can show a label such as `seq=1.2` (`--seq-label` or `ZBUILD_STAGE_IO_SEQ_LABEL`). Only the label on screen changes; the stored sequence stays an integer.
- **Destinations:**
  - `file`: writes `<stage>-<seq>.json` under `${ZBUILD_STATE_DIR:-$HOME/.zbuild/state}/artifacts/stage-io/`.
  - `stdout`: shows the banners on the file descriptor set by `ZBUILD_STAGE_IO_FD`.
  - `gh_comment`: posts at end time, as one merged record. The source file's header still describes it as a stub deferred to issue #440.
- **Environment variables:**
  - `ZBUILD_STAGE_IO_FD`: file descriptor for banners, default 2. It must be a non-negative integer. 0 and 1 are refused (return code 2) because they would collide with stdin and captured stdout. If the descriptor is not open for writing, stage-io warns once and falls back to 2.
  - `ZBUILD_STAGE_IO_SEQ_LABEL`: default sequence label for banners.
  - `ZBUILD_STAGE_IO_NOW_MS_OVERRIDE`: pins the clock to a fixed millisecond value, for deterministic snapshots.
- **Events:**
  - `stage_io.fd_fallback`: the banner descriptor fell back to 2. It is not emitted when `ZBUILD_TEST_MODE=1`.
  - `stage.io.error` with `reason=output_never_emitted`: a begin had no matching end.

## Advanced

_Newcomers can skip this section._

- **Governing ADR:** ADR-015 (stage-io capture chokepoint).
- **Pairing state:** begin and end are paired per process with Bash associative arrays keyed by `<stage>:<seq>`, so several captures can be in flight. A begin stores its input, kind, destinations and label.
- **Orphan finalizer:** stage-io installs its own `EXIT` trap, which does not chain the inherited one. Chaining would make plugin subshells fire the runner's abort trap and emit `pipeline.abort` once per subshell. For each unpaired begin, the finalizer emits `stage.io.error` and writes `<stage>-<seq>.partial.json` with `metadata.partial: "output_never_emitted"`. An unpaired `cycle` begin gets the event only, never a file.
- **Large inputs:** the finalizer passes the input to `jq` through a temporary file. Passing it as an argument can exceed the OS limit (128 KB on Linux) and lose the record.
- **Portability:** the banner time stamp uses the shell's own `printf '%(...)T'` first, then BSD `date -r`, then GNU `date -d @`.
- **Sourcing:** this is a sourced library that sets no shell options of its own, so it inherits the caller's `pipefail`. The descriptor is validated once at load, and a failure makes the source return 2.

_See docs/DOC-STYLE.md for the full prose standard._
