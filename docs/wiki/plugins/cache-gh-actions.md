# cache-gh-actions

cache-gh-actions is a GitHub Actions cache backend for zBuild that keeps copies of directories under the runner's temporary directory so later steps in the same job can reuse them. It is for people running zBuild in CI who want to avoid rebuilding the same files, and on a local machine without `RUNNER_TEMP` every lookup is simply a miss.

## How to use

Source the plugin and call its functions from a Bash script:

```bash
source plugins/tool/cache-gh-actions/plugin.sh

cache_push "deps-v1" ./deps       # stores ./deps under the key
cache_pull "deps-v1" ./restored   # prints CACHE_HIT or CACHE_MISS
cache_capabilities                # prints backend capabilities as JSON
```

To keep the cache across workflow runs, add an `actions/cache` step before the steps that use it, and choose a cache key that suits your project:

```yaml
- uses: actions/cache@v4
  with:
    path: ${{ runner.temp }}/zbuild-cache
    key: zbuild-cache-${{ runner.os }}-${{ github.run_id }}
    restore-keys: zbuild-cache-${{ runner.os }}-
```

## Reference

- **kind:** tool
- **version:** 0.1.0
- **tier_default:** none declared
- **store:** `$RUNNER_TEMP/zbuild-cache/<key>/`

| Function | Arguments | Behavior |
|---|---|---|
| `cache_pull` | `<key> <dest_dir>` | Copies the stored content into `dest_dir` and prints `CACHE_HIT`, or prints `CACHE_MISS` (return code 0) when nothing is stored. |
| `cache_push` | `<key> <src_dir>` | Copies `src_dir` into the store under `key`, replacing any earlier entry. |
| `cache_capabilities` | none | Prints `{"backend":"gh-actions-cache","capabilities":["github_actions","runner_temp","cross_job"]}`. |

**Keys** must not be empty, may contain only letters, digits, `_`, `.` and `-`, and must not contain `..`. An invalid key returns 2.

**Return codes:**

| Code | Meaning |
|---|---|
| 0 | Success, a miss, or a skipped push |
| 1 | Infrastructure error, such as a failed copy, a directory that could not be created, a `dest_dir` that is not a directory, a missing source directory, or a failed move into the store |
| 2 | Invalid key |

**Environment:**

- `RUNNER_TEMP`: must be an absolute path to an existing directory, and not `/`.
- `ZBUILD_CACHE_MAX_MB`: size limit for a push in megabytes, default 2048.

## Advanced

_Newcomers can skip this section._

- **Backend contract:** this plugin is the GitHub Actions cache backend under ADR-011.
- **Graceful degradation:** when `RUNNER_TEMP` is unset or invalid, `cache_pull` prints `CACHE_MISS` and `cache_push` does nothing, both returning 0. Keys are still validated first.
- **Destination directory:** when `RUNNER_TEMP` is valid, `cache_pull` creates `dest_dir` even if the lookup is a miss.
- **Size guard:** if `src_dir` is larger than the limit, `cache_push` warns, removes the existing entry for that key so it cannot produce a stale `CACHE_HIT`, skips the push, and returns 0.
- **Push safety:** content is first copied to `<key>.tmp.<pid>`, then swapped into place under `flock` on `.lock.<key>`. The swap removes the old entry before moving the new one in. The lock file is removed afterwards.
- **Persistence:** the plugin only writes to the runner's temporary directory. Persistence across workflow runs comes from the surrounding workflow's `actions/cache` step.
- **Sourcing:** the file is a sourced library with a load guard (`_ZBUILD_CACHE_GHA_LOADED`) and does not set `set -euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
