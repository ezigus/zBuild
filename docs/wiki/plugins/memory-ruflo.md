# memory-ruflo

memory-ruflo is an optional memory backend for zBuild that stores and searches notes using ruflo's HNSW vector index. It is for users who want semantic search over what zBuild remembers about a project.

## How to use

Install `ruflo` and `jq` and make sure both are on your `PATH`. Then, from the zBuild repository root, load the plugin and call its functions:

```bash
source plugins/tool/memory-ruflo/plugin.sh

memory_backend_init                        # exit 0 when ruflo is found
memory_put notes build-hint "run lint first"
memory_get notes build-hint                # empty output means a miss
memory_search notes "what to run" --limit 5
```

Always call `memory_backend_init` before the other functions, because it sets the project-specific namespace prefix. It checks only for `ruflo`, so a successful result does not confirm that `jq` is installed.

## Reference

| Field | Value |
|---|---|
| kind | tool |
| version | 0.0.1 |
| tier_default | T2 |
| hooks | not listed |
| requires | `ruflo`, `jq` on `PATH` |
| inputs | not listed |
| outputs | not listed |
| capabilities | `vector_search`, `hnsw`, `namespacing`, `persistence` |

| Function | Behavior | Exit codes |
|---|---|---|
| `memory_capabilities` | Prints the capabilities as a JSON array. | 0 |
| `memory_backend_init` | Checks for `ruflo` and computes the project hash. | 0 ready; 1 `ruflo` not found |
| `memory_put <ns> <key> <value>` | Stores or updates a value. | 0 ok; 1 backend error; 2 empty namespace or key, or invalid key |
| `memory_get <ns> <key>` | Prints the value. A missing key or backend error prints nothing. | 0 |
| `memory_search <ns> <query> [--limit N]` | Runs a semantic search and prints `<key>\t<value>` per line, with newlines in values escaped as `\n`. The default limit is 10. | 0 ok or no matches; 1 backend error; 2 non-numeric limit |
| `memory_list_namespaces` | Prints this project's namespaces without the prefix, sorted and unique. | 0 |
| `memory_namespace_exists <ns>` | Checks whether the namespace holds any entry. | 0 exists; 1 empty name, absent or error |
| `memory_namespace_clear <ns>` | Deletes every key in the namespace. It is safe to repeat. | 0 ok; 1 listing or deletion failed |

`memory_put` rejects keys that are empty, contain `..`, start with `/`, or contain a newline.

## Advanced

_Newcomers can skip this section._

- **Pluggable backend:** ADR-011 covers pluggable memory backends. This plugin is a sourced library, so it does not set `set -euo pipefail`, and `_ZBUILD_MEMORY_RUFLO_LOADED` guards against loading it twice.
- **Namespace isolation:** the ruflo namespace is `zbuild-repo-<hash>-<ns>`. The hash is the first 12 hex characters of the SHA-256 of the project root path, taken from `ZBUILD_PROJECT_ROOT`, then `ZBUILD_ROOT`, then the current directory. Because it depends on the path, two checkouts of the same repository at different locations do not share notes.
- **Miss handling:** ruflo returns 1 both for a missing key and for backend errors, so `memory_get` treats every failure as a miss. `memory_search` treats 1 as "no matches" and only higher codes as errors.
- **Using `set -e`:** call `memory_search` and the namespace functions from a conditional, such as `if memory_namespace_exists notes; then`. Otherwise a non-zero result can end the calling script.
- **Listing limits:** `memory_list_namespaces` and `memory_namespace_clear` request at most 10000 entries from ruflo.
- **Search cost:** `memory_search` makes one `ruflo memory retrieve` call per result to fetch its value.
