# stage-io

stage-io is the part of zBuild that shows what each stage was given and what it produced, as INPUT and OUTPUT banners. It can also save a record of each exchange, so anyone running a pipeline can inspect it later.

## How to use

You don't call stage-io yourself; the engine does when a stage runs. You choose where a stage's input and output go by declaring `io.destinations` on that stage in the pipeline template:

```yaml
io:
  destinations: [stdout, file]   # stdout = terminal banners, file = saved record
```

A stage with no destinations produces no banners, records or events from stage-io.

Banners are written to stderr (file descriptor 2) by default, despite the destination's name `stdout`. To send them elsewhere, open a descriptor and point `ZBUILD_STAGE_IO_FD` at it before running your pipeline:

```bash
exec 4>stage-banners.log
export ZBUILD_STAGE_IO_FD=4
```

## Reference

- **Defined in:** `core/output/stage-io.sh`
- **Banners:** `stage_io_begin` reports the input, and a matching `stage_io_end` call reports the output. Banner headings carry an `HH:MM:SS UTC` time stamp.
- **Kinds:** `llm`, `command` and `computed`. A further `cycle` kind is terminal output only and is never written to disk.
- **Sequence:** `stage_io_begin` reserves the next sequence number for the stage and prints it, so the caller can pass it to the end call. Cycle members can show a hierarchical label such as `seq=1.2` (`--seq-label` or `ZBUILD_STAGE_IO_SEQ_LABEL`). Only the on-screen label changes; the stored sequence stays an integer.
- **Destinations:**
  - `stdout`: banners on the `ZBUILD_STAGE_IO_FD` descriptor.
  - `file`: `<stage>-<seq>.json` under `${ZBUILD_STATE_DIR:-$HOME/.zbuild/state}/artifacts/stage-io/`.
  - `gh_comment`: a single comment combining input and output, handled when the stage ends.
- **Environment variables:**
  - `ZBUILD_STAGE_IO_FD`: descriptor for banners, default 2. It must be a non-negative integer. Values 0 and 1 are refused with status 2, because they would collide with stdin and captured stdout. If the descriptor is not open for writing, stage-io warns once and falls back to 2.
  - `ZBUILD_STAGE_IO_SEQ_LABEL`: default sequence label for banners.
  - `ZBUILD_STAGE_IO_NOW_MS_OVERRIDE`: pins the clock to a fixed millisecond value, for deterministic snapshots.
- **Events:**
  - `stage_io.fd_fallback`: the banner descriptor fell back to 2. It is not emitted when `ZBUILD_TEST_MODE=1`.
  - `stage.io.error` with `reason=output_never_emitted`: a begin had no matching end.
- **Persona:** the mechanic also covers a `persona:` field.

## Advanced

_Newcomers can skip this section._

- **Governing ADR:** ADR-015 (stage-io capture chokepoint). The descriptor rules come from its §v4.
- **Pairing state:** begin and end are paired per process in Bash associative arrays keyed by `<stage>:<seq>`, so several captures per stage can be in flight. The file record and any comment are written at end time.
- **Orphan finalizer:** stage-io installs its own `EXIT` trap and does not chain the inherited one. Chaining would make plugin subshells fire the runner's abort trap and emit `pipeline.abort` once per subshell. For each unpaired begin, the finalizer emits `stage.io.error` and tries to write `<stage>-<seq>.partial.json` with `metadata.partial: "output_never_emitted"`. Unpaired `cycle` begins get the event only.
- **Large inputs:** the finalizer passes the input to `jq` through a temporary file. Passing it as an argument would hit the OS argument-size limit (128 KB on Linux) and lose the record.
- **Portability:** the banner time stamp uses the shell's `printf '%(...)T'` first, then BSD `date -r`, then GNU `date -d @`.
- **Sourcing:** this is a sourced library that sets no shell options, so it inherits the caller's `pipefail`. The descriptor is validated once at load, and an invalid value makes the `source` return 2.

_See docs/DOC-STYLE.md for the full prose standard._
