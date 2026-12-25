# memory-sqlite

memory-sqlite stores zBuild's memory in a local SQLite database, so notes and findings persist across runs without a server. It is the default memory backend, for anyone running zBuild who wants persistent, searchable storage organized into namespaces.

## How to use

The engine loads this plugin when it initializes memory, so there is no command to run directly. It needs `sqlite3` on the `PATH`. You can optionally choose the database file or tune the lock wait:

```bash
export ZBUILD_MEMORY_DB="$HOME/.zbuild/state/memory.db"   # optional
export ZBUILD_MEMORY_SQLITE_BUSY_TIMEOUT_MS=5000          # optional
```

Once the engine has sourced the plugin, call its functions like this:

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
| tier_default | none (the plugin calls no model) |

**Capabilities** (`memory_capabilities`): `text_search`, `namespacing`, `persistence`.

**Database path** (first match wins):

1. `ZBUILD_MEMORY_DB`
2. `${ZBUILD_STATE_DIR}/memory.db`
3. `~/.zbuild/state/memory.db`

**Environment**

| Variable | Meaning |
|---|---|
| `ZBUILD_MEMORY_DB` | Database file path |
| `ZBUILD_STATE_DIR` | Directory holding `memory.db` |
| `ZBUILD_MEMORY_SQLITE_BUSY_TIMEOUT_MS` | Lock wait in milliseconds. The default is 5000 and the maximum is 60000. A value that is not a non-negative integer falls back to 5000. |

**Functions**

| Function | Behavior | Exit codes |
|---|---|---|
| `memory_backend_init` | Creates the directory, the `memory` table (WAL mode) and a namespace index. | 0 success; 2 `sqlite3` missing or schema setup failed |
| `memory_put <ns> <key> <value>` | Inserts or replaces the value and stamps `updated_at`. | 0 success; 1 backend error; 2 empty namespace or key |
| `memory_get <ns> <key>` | Prints the value. Empty output means a miss. | 0 success or miss; 1 backend error |
| `memory_search <ns> <query> [--limit N]` | Substring match on key or value. Prints `key<TAB>value` per line, with newlines in values written as `\n`. | 0 success or no matches; 1 backend error; 2 bad `--limit` |
| `memory_list_namespaces` | Prints each namespace, sorted. | 0 success; 1 backend error |
| `memory_namespace_exists <ns>` | Reports whether the namespace holds any entries. | 0 exists; 1 absent or backend error |
| `memory_namespace_clear <ns>` | Deletes every entry in the namespace. Safe to repeat. | 0 success; 1 backend error |

The table is `memory(namespace, key, value, updated_at)` with primary key `(namespace, key)`.

## Advanced

_Newcomers can skip this section._

- **Pluggable backend (ADR-011):** This is the default implementation of the memory backend contract. `memory_init` sources it and calls `memory_backend_init`.
- **Concurrency (issue #303):** SQLite allows one writer at a time. Every database call sets `.timeout` through `-cmd`, so a blocked connection waits and retries instead of failing immediately and losing the write. `-cmd ".timeout N"` is used rather than `PRAGMA busy_timeout`, which would echo a value on stdout.
- **Injection safety:** The timeout is validated as a non-negative integer and clamped before it reaches `sqlite3`, because an unvalidated value could inject dot-commands or SQL. `--limit` must also be a non-negative integer. Keys, namespaces, values and search queries are single-quote escaped by `_sqlite3_quote`. The schema SQL is a quoted heredoc with no shell interpolation. Search escapes `\`, `%` and `_` so the query matches them literally.
- **`set -e` caution:** `memory_namespace_exists` returns 1 for an absent namespace, so call it inside a condition, such as `if memory_namespace_exists "$ns"; then ...; fi`.
- **Sourcing:** The file is a sourced library with a load guard (`_ZBUILD_MEMORY_SQLITE_LOADED`) and does not set `-euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
