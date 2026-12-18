# memory-sqlite

memory-sqlite stores zBuild's memory in a local SQLite database, so notes and findings persist across runs without any server. It is the default memory backend, for anyone running zBuild who wants persistent, searchable, namespaced storage.

## How to use

The engine loads this plugin when it initializes memory; there is no command to run directly. It needs `sqlite3` on the `PATH`. Optionally point it at a database file or tune the lock wait:

```bash
export ZBUILD_MEMORY_DB="$HOME/.zbuild/state/memory.db"   # optional
export ZBUILD_MEMORY_SQLITE_BUSY_TIMEOUT_MS=5000          # optional
```

Calling the functions after the engine has sourced the plugin:

```bash
memory_put "notes" "build-cmd" "npm test"
memory_get "notes" "build-cmd"
memory_search "notes" "npm" --limit 10
memory_list_namespaces
memory_namespace_clear "notes"
```

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.0.1 |
| tier_default | none (no model is called) |

**Capabilities** (`memory_capabilities`): `text_search`, `namespacing`, `persistence`.

**Database path**, first match wins:
1. `ZBUILD_MEMORY_DB`
2. `${ZBUILD_STATE_DIR}/memory.db`
3. `~/.zbuild/state/memory.db`

**Environment**

| Variable | Meaning |
|---|---|
| `ZBUILD_MEMORY_DB` | Database file path |
| `ZBUILD_STATE_DIR` | Directory holding `memory.db` |
| `ZBUILD_MEMORY_SQLITE_BUSY_TIMEOUT_MS` | Lock wait in ms. Default 5000, maximum 60000. A non-integer falls back to 5000. |

**Functions**

| Function | Behavior | Exit codes |
|---|---|---|
| `memory_backend_init` | Creates the directory, the `memory` table (WAL mode) and a namespace index. | 0 ok; 2 `sqlite3` missing or schema failed |
| `memory_put <ns> <key> <value>` | Inserts or replaces the value and stamps `updated_at`. | 0 ok; 1 backend error; 2 empty ns or key |
| `memory_get <ns> <key>` | Prints the value. Empty output means a miss. | 0 (also on a miss); 1 backend error |
| `memory_search <ns> <query> [--limit N]` | Substring match on key or value. Prints `key<TAB>value` per line, with newlines in values written as `\n`. | 0 (also with no matches); 1 backend error; 2 bad `--limit` |
| `memory_list_namespaces` | Prints each namespace, sorted. | 0; 1 backend error |
| `memory_namespace_exists <ns>` | Reports whether the namespace holds any entries. | 0 exists; 1 absent |
| `memory_namespace_clear <ns>` | Deletes every entry in the namespace. Safe to repeat. | 0; 1 backend error |

The table is `memory(namespace, key, value, updated_at)` with primary key `(namespace, key)`.

## Advanced

_Newcomers can skip this section._

- **Pluggable backend (ADR-011):** this is the default implementation of the memory backend contract; `memory_init` sources it and calls `memory_backend_init`.
- **Concurrency (issue #303):** SQLite allows one writer at a time. Every read and write goes through `_sqlite3_with_timeout`, which sets `.timeout` through `-cmd`, so a blocked connection waits and retries instead of silently losing the write. `-cmd` is used rather than `PRAGMA busy_timeout`, which would echo a value on stdout.
- **Injection safety:** the timeout is validated as a non-negative integer and clamped before it reaches `sqlite3`, since an unvalidated value could inject dot-commands or SQL. Keys, namespaces and values are single-quote escaped by `_sqlite3_quote`. The schema SQL is a quoted heredoc with no shell interpolation. Search escapes `\`, `%` and `_` so the query matches literally.
- **Set -e caution:** `memory_namespace_exists` returns 1 for an absent namespace, so call it as `memory_namespace_exists "$ns" || true` under `set -e`.
- **Sourcing:** the file is a sourced library with a load guard (`_ZBUILD_MEMORY_SQLITE_LOADED`) and does not set `-euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
