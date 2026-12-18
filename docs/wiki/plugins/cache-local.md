# cache-local

cache-local is a local filesystem cache backend that lets zBuild stages save and restore directories of files between runs on the same machine, so repeated work can be skipped.

## How to use

The plugin is a sourced bash library, not a command. Source `plugins/tool/cache-local/plugin.sh`, then call its functions with a cache key and a directory:

```bash
source plugins/tool/cache-local/plugin.sh

# Save a directory under a key
cache_push "deps-v1" ./node_modules

# Restore it later; prints CACHE_HIT or CACHE_MISS
cache_pull "deps-v1" ./node_modules
```

Set `ZBUILD_CACHE_DIR` to change where entries are stored (default `~/.zbuild/cache`).

## Reference

- **kind:** tool
- **version:** 0.1.0
- **tier_default:** none (the plugin does not call a model)

### Functions

| Function | Arguments | Behavior |
|---|---|---|
| `cache_pull` | `<key> <dest_dir>` | Creates `dest_dir`, copies the cached entry into it, and prints `CACHE_HIT` or `CACHE_MISS`. A miss is normal and returns 0. |
| `cache_push` | `<key> <src_dir>` | Stores the contents of `src_dir` under `key`, replacing any existing entry. |
| `cache_capabilities` | none | Prints `{"backend":"local","capabilities":["local_filesystem","persistent"]}`. |

### Keys

A key may contain only letters, digits, `_`, `.` and `-`, and must not contain `..`. An empty or invalid key prints `cache: invalid key: <key>` to stderr and returns 2.

### Return codes

| Code | Meaning |
|---|---|
| 0 | Success, or a cache miss on `cache_pull` |
| 1 | Failure: could not create a directory, the source directory is missing (`cache_push`), or a copy or move failed |
| 2 | Invalid key |

### Environment

| Variable | Default | Purpose |
|---|---|---|
| `ZBUILD_CACHE_DIR` | `~/.zbuild/cache` | Root directory holding cache entries, one subdirectory per key |

## Advanced

_Newcomers can skip this section._

- **Atomic writes:** `cache_push` copies into `<key>.tmp`, removes the old entry, then moves the temporary directory into place. A failed copy or move removes the temporary directory. The old entry is removed just before the move, so a failed move leaves no entry for that key.
- **Stale temporary directories:** a leftover `<key>.tmp` is deleted at the start of the next push for that key.
- **Sourced library:** the file does not set `set -euo pipefail`; it inherits the caller's shell options.
- **Backend:** this is the local backend described in ADR-011 (backends and platforms). Entries are not shared between machines and persist until removed.
- **Concurrency:** the temporary path is per key, so two concurrent pushes to the same key can collide.
