# event-bus

The event bus is the one place zBuild records what happened during a run: every stage, plugin and engine step writes a structured event, and anyone debugging or auditing a run reads them back from a single file.

## How to use

Source the library and call `eb_emit_event` with an event type and optional `key=value` pairs:

```bash
source core/event-bus/event-bus.sh
eb_emit_event plugin.run.start plugin=build kind=tool
```

The envelope fields come from environment variables the engine sets at dispatch: `ZBUILD_RUN_ID`, `ZBUILD_ISSUE`, `ZBUILD_PLUGIN`, `ZBUILD_PLUGIN_KIND`, `ZBUILD_CURRENT_STAGE`, `ZBUILD_STAGE_IO_SEQ_LABEL` and `ZBUILD_UNIT`. To read events back, read the run's `events.jsonl`.

## Reference

- **Defined in:** `core/event-bus/event-bus.sh`
- **Storage:** one JSONL file, `events.jsonl`, written under a `flock` lock (`events.jsonl.lock`). It is the only record and the only read path. The SQLite mirror was removed (ADR-065 §5).
- **Location:** an explicit `ZBUILD_EVENTS_DIR` wins. Otherwise a pinned `ZBUILD_EVENTS_JSONL` sets the directory from its own path. With neither set, events go to a process-scoped directory `ephemeral-events/<pid>` under the data root, never the shared global store and never `${TMPDIR}`. Engine runs always pin the location to `runs/<run_id>/`.
- **Schema file:** `ZBUILD_EVENT_SCHEMA` (default `config/event-schema.json`).
- **Envelope:** `ts` (UTC, milliseconds), `run_id`, `issue` (non-negative integer, otherwise 0), `type`, `plugin`, `kind`, `data`, `schema_version` (1). `stage`, `seq` and `unit` appear only when set and valid: `seq` must be digits and dots, and `unit` is omitted when it equals the stage.
- **Payload:** each `key=val` argument becomes a `data` field. A later duplicate key wins. ANSI escape sequences are stripped from every value.
- **Plugin and kind fallback:** when the exported context is absent, `plugin=` and `kind=` in the payload fill the envelope.
- **Unknown types:** schema-as-warn. An unknown event type prints a warning to stderr and is still written. The known set is the engine config plus every manifest's `provides.events`.
- **Failure behavior:** an event that cannot be built is dropped, never fatal to the caller.

## Advanced

_Newcomers can skip this section._

- The library is sourced, so it inherits the caller's `pipefail` settings and must not set `set -euo pipefail` itself.
- Plain ASCII events are built by the shell, spelled exactly as `jq` would write them. Any non-ASCII byte, or an issue number over 15 digits, falls back to `jq`. This keeps the hot path free of subprocesses (ADR-065 §5).
- Unknown-type checks are an associative-array lookup. The known-type set is composed once per process and cached per run by `known-types.sh` (#1717).
- The timestamp comes from `EPOCHREALTIME`, not `date`, and does not read `ZBUILD_PLATFORM`, which describes the target project rather than the host (#1806).
- The `stage` field scopes the router's C6 redaction precondition per stage, so sibling map members cannot satisfy each other's check (ADR-004, ADR-021 §1). The `seq` label lets the run-status comment pair a stage's start and end (#2131, ADR-064). The `unit` field is defined in ADR-054 §3.1 (#1706).
- The unpinned default lives under the data root, not `${TMPDIR}`, because ADR-059 §1 makes the path the keying for reclamation, and ADR-023 rejects `${TMPDIR}` for durable state (#2004, #1571).

_See docs/DOC-STYLE.md for the full prose standard._
