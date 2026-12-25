# memory-ruflo

memory-ruflo is an optional memory backend for zBuild that stores and searches notes with the ruflo tool, for users who want to search what zBuild remembers about a repository by meaning.

## How to use

Install `ruflo` and `jq` so both are on your `PATH`. Then source `plugins/tool/memory-ruflo/plugin.sh`, initialize the backend once, and call its functions:

```bash
source plugins/tool/memory-ruflo/plugin.sh
memory_backend_init                      # exit 0 when ruflo is found
memory_put notes build-hint "run the unit tests first"   # store a value
memory_get notes build-hint              # print it; empty output means a miss
memory_search notes "how to test" --limit 5
```

`warn` must be defined by the calling shell for the plugin's warning messages to appear. Each project root gets its own namespace prefix, which keeps the notes of different projects apart in a shared ruflo store.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.0.1 |
| tier_default | T2 |
| requires | `ruflo` and `jq` on `PATH` |
| capabilities | `vector_search`, `hnsw`, `namespacing`, `persistence` |

Manifest values for hooks, inputs and outputs are not covered on this page.

`memory_backend_init` checks only for `ruflo`. Without `jq`, reads and searches can return empty results instead of reporting an error.

| Function | Behavior | Exit codes |
|---|---|---|
| `memory_capabilities` | Prints the capabilities JSON array. | 0 |
| `memory_backend_init` | Checks for `ruflo` and computes the project hash. | 0 ready; 1 `ruflo` not found |
| `memory_put <ns> <key> <value>` | Stores or updates a value. | 0 ok; 1 backend error; 2 empty namespace or key, or rejected key |
| `memory_get <ns> <key>` | Prints the value. A missing key or backend error prints nothing. | 0 always |
| `memory_search <ns> <query> [--limit N]` | Semantic search. Prints `<key>\t<value>` per line, with newlines in values shown as `\n`. The default limit is 10. | 0 ok or no matches; 1 backend error; 2 invalid limit |
| `memory_list_namespaces` | Prints this project's namespaces, sorted and unique, without the prefix. | 0 |
| `memory_namespace_exists <ns>` | Checks whether the namespace holds any key. | 0 exists; 1 absent, empty name or error |
| `memory_namespace_clear <ns>` | Deletes the keys in the namespace. It is safe to repeat. | 0 ok or nothing to delete; 1 listing or deletion failed |

`memory_put` rejects keys that contain `..`, start with `/`, or contain a newline.

## Advanced

_Newcomers can skip this section._

- **Pluggable backend:** this plugin implements a memory backend under ADR-011. It is a sourced library, so it does not set `set -euo pipefail`, and `_ZBUILD_MEMORY_RUFLO_LOADED` guards against loading it twice.
- **Namespace isolation:** the ruflo namespace is `zbuild-repo-<hash>-<ns>`. The hash is the first 12 hex characters of the SHA-256 of the project root. The root comes from `ZBUILD_PROJECT_ROOT`, then `ZBUILD_ROOT`, then the current directory. Hashing uses `sha256sum`, or `shasum -a 256` if that is missing.
- **Initialization order:** call `memory_backend_init` before any other operation, because it sets the hash used in every namespace.
- **Miss handling:** ruflo returns 1 both for a missing key and for backend errors, so `memory_get` treats every failure as a miss. `memory_search` treats 1 as "no matches" and only higher codes as errors.
- **Using `set -e`:** `memory_search`, `memory_list_namespaces`, `memory_namespace_exists` and `memory_namespace_clear` capture ruflo's exit code after the command runs. Under `set -e`, a failing ruflo call can stop the shell before that code is handled. Call these functions in a conditional, such as `if memory_namespace_exists notes; then`.
- **Listing limits:** `memory_list_namespaces` and `memory_namespace_clear` request at most 10000 entries from ruflo.
- **Search cost:** `memory_search` makes one `ruflo memory retrieve` call per result to fetch its full value.
