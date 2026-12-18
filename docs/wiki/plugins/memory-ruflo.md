# memory-ruflo

memory-ruflo is an optional memory backend for zBuild that stores and searches notes in ruflo's HNSW vector index, for users who want semantic search over what zBuild remembers about a repository.

## How to use

Install `ruflo` and `jq` so both are on your `PATH`; the plugin refuses to start without them. Then select it as the memory backend. The engine calls `memory_backend_init` once, then the functions below:

```bash
memory_backend_init                      # exit 0 when ruflo and jq are found
memory_put notes build-hint "use T2"     # store a value
memory_get notes build-hint              # print it; empty output means a miss
memory_search notes "which tier" --limit 5
```

Each repository gets its own namespace prefix, so two projects using the same ruflo store never see each other's notes.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.0.1 |
| tier_default | T2 |
| requires | `ruflo`, `jq` on `PATH` |
| capabilities | `vector_search`, `hnsw`, `namespacing`, `persistence` |

Functions and exit codes:

| Function | Behavior | Exit codes |
|---|---|---|
| `memory_capabilities` | Prints the capabilities JSON array. | 0 |
| `memory_backend_init` | Checks for `ruflo` and `jq`, computes the repo hash. | 0 ready; 1 missing dependency |
| `memory_put <ns> <key> <value>` | Stores or upserts a value. | 0 ok; 1 backend error; 2 empty namespace or key, or invalid key |
| `memory_get <ns> <key>` | Prints the value. A missing key or backend error prints nothing. | 0 always |
| `memory_search <ns> <query> [--limit N]` | Semantic search; prints `<key>\t<value>` per line, with newlines in values escaped as `\n`. Default limit 10. | 0 (no matches included); 1 error; 2 non-numeric limit |
| `memory_list_namespaces` | Prints this repo's namespaces, prefix stripped, sorted and unique. | 0 always |
| `memory_namespace_exists <ns>` | Checks whether the namespace holds any key. | 0 exists; 1 absent or error |
| `memory_namespace_clear <ns>` | Deletes every key in the namespace; safe to repeat. | 0 ok; 1 any delete failed |

Keys are rejected when they are empty, contain `..`, start with `/`, or contain a newline.

## Advanced

_Newcomers can skip this section._

- **Pluggable backend:** this plugin implements the memory backend contract from ADR-011. It is a sourced library, so it does not set `set -euo pipefail`, and it guards against double loading with `_ZBUILD_MEMORY_RUFLO_LOADED`.
- **Namespace isolation:** the ruflo namespace is `zbuild-repo-<hash>-<ns>`. The hash is the first 12 hex characters of the SHA-256 of the canonicalized project root, taken from `ZBUILD_PROJECT_ROOT`, then `ZBUILD_ROOT`, then the current directory. It uses `sha256sum` or falls back to `shasum -a 256`.
- **Miss handling:** ruflo returns rc=1 both for "key not found" and for backend errors, so `memory_get` treats every failure as a miss. `memory_search` treats rc=1 as "no matches" and only rc above 1 as an error.
- **Set -e caution:** `memory_namespace_exists` returns 1 for an absent namespace, so call it as `memory_namespace_exists ns || true` under `set -e`.
- **Listing limits:** `memory_list_namespaces` and `memory_namespace_clear` read at most 10000 entries from ruflo.
- **Search cost:** `memory_search` makes one `ruflo memory retrieve` call per hit to fetch the full value.
- **Source note:** the key-extraction `jq` filters in `memory_search`, `memory_list_namespaces` and `memory_namespace_clear` appear partly redacted (`<private>`) in the supplied source, so the exact field read for each key is not documented here.
