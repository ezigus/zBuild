# cache-gh-actions

cache-gh-actions is a GitHub Actions cache backend for zBuild that stores pipeline artifacts under the runner's temporary directory so later steps in the same run can reuse them. It is for people running zBuild in CI who want faster repeat steps, and it degrades quietly to "always a miss" on a local machine.

## How to use

Select this backend as the cache provider in your zBuild configuration; the engine then calls its functions for you. To keep the cache across workflow runs, add an `actions/cache` step to your workflow that saves and restores `$RUNNER_TEMP/zbuild-cache`.

The functions can also be sourced and called directly:

```bash
source plugins/tool/cache-gh-actions/plugin.sh

cache_pull "deps-v1" ./deps     # prints CACHE_HIT or CACHE_MISS
cache_push "deps-v1" ./deps     # stores ./deps under the key
cache_capabilities              # prints backend capabilities as JSON
```

Set `ZBUILD_CACHE_MAX_MB` to change the size limit (default 2048).

## Reference

- **kind:** tool
- **version:** 0.1.0
- **tier_default:** none declared
- **store:** `$RUNNER_TEMP/zbuild-cache/<key>/`

| Function | Arguments | Behavior |
|---|---|---|
| `cache_pull` | `<key> <dest_dir>` | Copies the stored content into `dest_dir` and prints `CACHE_HIT`, or prints `CACHE_MISS` (rc 0) when nothing is stored. |
| `cache_push` | `<key> <src_dir>` | Copies `src_dir` into the store under `key`, replacing any earlier entry. |
| `cache_capabilities` | none | Prints `{"backend":"gh-actions-cache","capabilities":["github_actions","runner_temp","cross_job"]}`. |

**Keys** may contain only letters, digits, `_`, `.` and `-`, and must not contain `..`. An invalid key returns 2.

**Return codes:**

| Code | Meaning |
|---|---|
| 0 | Success, a miss, or a skipped no-op |
| 1 | Infrastructure error: copy failed, directory could not be created, `dest_dir` is a file, source directory missing, or the atomic move failed |
| 2 | Invalid key |

**Environment:**

- `RUNNER_TEMP`: must be an absolute path to an existing directory, and not `/`.
- `ZBUILD_CACHE_MAX_MB`: size limit for a push, default 2048.

## Advanced

_Newcomers can skip this section._

- **Backend contract:** this plugin implements the cache backend described in ADR-011 (backends and platforms).
- **Graceful degradation:** when `RUNNER_TEMP` is unset, relative, `/`, or not a directory, `cache_pull` prints `CACHE_MISS` and `cache_push` does nothing, both returning 0. Local pipelines therefore run unchanged.
- **Size guard:** if `src_dir` is larger than the limit, `cache_push` warns, removes the existing entry for that key so a stale `CACHE_HIT` cannot occur, skips the push, and returns 0.
- **Atomic push:** content is copied to `<key>.tmp.<pid>`, then swapped into place under `flock` on `.lock.<key>`, so concurrent pushes cannot nest one directory inside another. The lock file is removed afterwards.
- **Scope:** the store is only within-run. Cross-run persistence is the workflow's `actions/cache` step, not this plugin.
- **Sourcing:** the file is a sourced library with a load guard (`_ZBUILD_CACHE_GHA_LOADED`) and does not set `set -euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
