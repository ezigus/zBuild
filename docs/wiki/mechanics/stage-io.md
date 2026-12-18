# stage-io

stage-io is the part of zBuild that shows what each stage was given and what it produced, as INPUT and OUTPUT banners, and saves a record of each exchange so you can inspect it later.

## How to use

You normally don't call stage-io yourself; the engine does when a stage runs. To control where the banners go, set `ZBUILD_STAGE_IO_FD` before running a pipeline:

```bash
# Default: banners go to stderr (fd 2)
zbuild run

# Send banners to a dedicated file descriptor (3 or higher, and it must be open for write)
ZBUILD_STAGE_IO_FD=3 zbuild run 3>stage-banners.log
```

To have a stage's input and output saved to disk, declare `io.destinations` on that stage in the template. Without destinations, stage-io does nothing and costs nothing.

## Reference

- **Defined in:** `core/output/stage-io.sh`
- **Banners:** `stage_io_begin` prints an INPUT banner (stage, kind, sequence label, input head). A matching end call prints the OUTPUT banner. The heading carries a right-aligned `HH:MM:SS UTC` time stamp.
- **Kinds:** `llm`, `command`, `computed` (the file destination is implemented for `llm`; the others are deferred), plus `cycle`, which is terminal chrome only and never written to disk.
- **Sequence:** `stage_io_begin` reserves the next sequence number for the stage and prints it, so the caller can pass it to the end call. Cycle members can show a hierarchical label such as `seq=1.2` (`--seq-label` or `ZBUILD_STAGE_IO_SEQ_LABEL`). Only the on-screen label changes; the stored sequence stays an integer.
- **Destinations:**
  - `file`: writes `<stage>-<seq>.json` under `${ZBUILD_STATE_DIR:-$HOME/.zbuild/state}/artifacts/stage-io/`.
  - `stdout` and `gh_comment`: stubs that log "deferred to #440" and return 0.
- **Environment variables:**
  - `ZBUILD_STAGE_IO_FD`: fd for banners. Default 2. Must be a non-negative integer; 0 and 1 are refused (exit 2) because they would collide with stdin and captured stdout. If the fd is not open for write, stage-io warns once and falls back to fd 2.
  - `ZBUILD_STAGE_IO_NOW_MS_OVERRIDE`: pins the clock to a fixed millisecond value, for deterministic snapshots.
  - `ZBUILD_STAGE_IO_SEQ_LABEL`: default sequence label for banners.
- **Events:** `stage_io.fd_fallback` (fd fell back to 2; not emitted when `ZBUILD_TEST_MODE=1`) and `stage.io.error` with `reason=output_never_emitted` (a begin without an end).
- **Persona:** the per-stage `persona:` field is part of this mechanic's summary, but the part of the source supplied here does not show how it is handled.

## Advanced

_Newcomers can skip this section._

- **Governing ADR:** ADR-015 (stage-io capture chokepoint). Banner fd rules come from its §v4.
- **Pairing state:** begin and end are paired per process with Bash 5 associative arrays keyed by `<stage>:<seq>`, so several captures per stage can be in flight. A begin stores its input, kind, destinations and label; the file artifact and any comment are written at end time as one merged record.
- **Orphan finalizer:** stage-io installs its own `EXIT` trap, which does not chain the inherited one. Chaining would make plugin subshells fire the runner's abort trap and emit `pipeline.abort` once per subshell. For each unpaired begin it emits `stage.io.error` and writes `<stage>-<seq>.partial.json` with `metadata.partial: "output_never_emitted"`. Unpaired `cycle` begins get the event only, never a file.
- **Large inputs:** the input reaches `jq` through a temporary file, because passing it as an argument hits the OS argument-size limit (128 KB on Linux) and the record would be lost.
- **Redaction:** the module sources `core/redaction/scope-redaction.sh`; text bound for a model passes through `apply_scope_redaction`.
- **Portability:** the time stamp uses the shell's own `printf '%(...)T'` first, then BSD `date -r`, then GNU `date -d @`.
- **Sourcing:** it is a sourced library and sets no shell options of its own, so it inherits the caller's `pipefail`. Validation of the fd runs once at load; failure makes the source return 2.

_See docs/DOC-STYLE.md for the full prose standard._
