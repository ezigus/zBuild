# cache-gh-actions

cache-gh-actions is a GitHub Actions cache backend for zBuild that stores files under the runner's temporary directory so later steps in the same job can reuse them. It is for people running zBuild in CI who want to avoid repeating work, and on a local machine without `RUNNER_TEMP` it skips caching instead of failing.

## How to use

The plugin is a Bash library. From the root of the zBuild repository, source it and call its functions:

```bash
source plugins/tool/cache-gh-actions/plugin.sh

cache_push "deps-v1" ./deps       # stores the contents of ./deps under the key
cache_pull "deps-v1" ./restored   # prints CACHE_HIT or CACHE_MISS
cache_capabilities                # prints backend capabilities as JSON
```

To keep the cache across jobs or workflow runs, add an `actions/cache` step to your workflow that saves and restores `$RUNNER_TEMP/zbuild-cache`.

Set `ZBUILD_CACHE_MAX_MB` to change the size limit for a push (default 2048).

## Reference

- **kind:** tool
- **version:** 0.1.0
- **hooks, requires, inputs, outputs:** not included in the source data for this page
- **tier_default:** none given
- **store:** `$RUNNER_TEMP/zbuild-cache/<key>/`

| Function | Arguments | Behavior |
|---|---|---|
| `cache_pull` | `<key> <dest_dir>` | Copies the stored content into `dest_dir` and prints `CACHE_HIT`, or prints `CACHE_MISS` (return code 0) when nothing is stored. When `RUNNER_TEMP` is valid, `dest_dir` is created if needed, even on a miss. Files already in `dest_dir` are kept unless a cached file overwrites them. |
| `cache_push` | `<key> <src_dir>` | Copies the contents of `src_dir` into the store under `key`, replacing any earlier entry. |
| `cache_capabilities` | none | Prints `{"backend":"gh-actions-cache","capabilities":["github_actions","runner_temp","cross_job"]}`. |

**Keys** may contain only letters, digits, `_`, `.` and `-`, and must not be empty or contain `..`. An invalid key returns 2.

**Return codes:**

| Code | Meaning |
|---|---|
| 0 | Success, a miss, or a skipped push |
| 1 | Error, such as a failed copy or move, a directory that could not be created, a `dest_dir` that is not a directory, or a missing source directory |
| 2 | Invalid key |

**Environment:**

- `RUNNER_TEMP`: must be an absolute path to an existing directory, and not `/`.
- `ZBUILD_CACHE_MAX_MB`: size limit for a push, default 2048.

## Advanced

_Newcomers can skip this section._

- **Backend contract:** the source file identifies this plugin as the GitHub Actions cache backend under ADR-011.
- **Graceful degradation:** when `RUNNER_TEMP` is unset, relative, `/`, or not a directory, `cache_pull` prints `CACHE_MISS` and `cache_push` does nothing, both returning 0. Invalid keys still return 2.
- **Size guard:** if `src_dir` is larger than the limit, `cache_push` warns, removes the existing entry for that key so it cannot produce a stale `CACHE_HIT`, skips the push, and returns 0.
- **Push sequence:** content is first copied to `<key>.tmp.<pid>`. Then, under `flock` on `.lock.<key>`, the old entry is removed and the temporary directory is moved into place. `cache_pull` does not take this lock. The lock file is deleted after each push, so the lock does not guarantee exclusion when three or more pushes to one key overlap.
- **Persistence:** the plugin writes only to the runner's temporary directory. Persistence beyond the current job is the job of the workflow's `actions/cache` step.
- **Sourcing:** the file has a load guard (`_ZBUILD_CACHE_GHA_LOADED`) and does not set `set -euo pipefail`.

_See docs/DOC-STYLE.md for the full prose standard._
