# state-and-resume

zBuild writes its run state to disk atomically, so a run that is killed or loses power can pick up where it stopped instead of starting over.

## How to use

Source `core/state/resume.sh` from engine or plugin code, then call its functions on a run's state file:

```bash
source core/state/resume.sh

# Decide what to do with a run's state file
case "$(get_resume_recommendation "$state_file")" in
    auto_resume)
        resume_state "$state_file" || exit 1
        ;;
    manual_resume_only)
        echo "needs a human to resume"
        ;;
    fresh_start)
        # init_state never overwrites, so only call it when there is no file
        if [[ -f "$state_file" ]]; then
            echo "state file exists with nothing to resume: $state_file"
        elif ! init_state "$state_file" "$run_id" 42 "$engine_sha" "$engine_branch"; then
            exit 1
        fi
        ;;
esac

# Read and update fields of an existing state file
get_state_field "$state_file" '.current_iteration' 0
set_state_field "$state_file" '.current_iteration' 3
increment_iteration "$state_file"
```

Call `init_state` as `if ! init_state ...` or with `||`. A bare call under `set -e` can die before the function's diagnostic and cleanup run.

## Reference

Defined in `core/state/resume.sh`. It is a sourced library: it inherits the caller's shell options and does not set `set -euo pipefail` itself.

### Functions

| Function | Behavior |
|---|---|
| `init_state <file> [run_id] [issue] [engine_sha] [engine_branch]` | Creates the state file. Returns 1 if the file already exists, if the write fails, or if the file is empty afterwards (a partial or empty file from a failed write is removed). Emits `pipeline.init`. |
| `resume_state <file>` | Reads the state and checks `schema_version`. Returns 0 if usable, 1 if unreadable, 2 if the schema version is not 1. Emits `pipeline.resume` on success. |
| `get_state_field <file> <jq_path> [default]` | Reads one field. Returns the default if the file is missing, the field is unset, or the file is corrupt beyond recovery (main file and `.bak` both bad). |
| `set_state_field <file> <jq_path> <json_value>` | Updates one field under a lock and refreshes `updated_at`. The value must be JSON-encoded, e.g. `3` or `"complete"`. |
| `increment_iteration <file>` | Bumps `current_iteration` and prints the new value. |
| `zbuild_run_is_live <file>` | Returns 0 only for a provably live run: `status=in_progress` and `updated_at` under 24 hours old. Returns 1 in every other case, including missing or unparseable data. |
| `get_resume_recommendation <file>` | Prints `auto_resume`, `manual_resume_only`, or `fresh_start`. |

### Resume decision table

| Status | Age of `updated_at` | Result |
|---|---|---|
| `in_progress` | under 24 hours | `auto_resume` |
| `in_progress` | 24 hours or more, or missing | `manual_resume_only` |
| `interrupted` | any | `auto_resume` |
| `aborted`, `timed_out` | any | `manual_resume_only` |
| `complete`, unset, unknown, or no state file | any | `fresh_start` |

### State file fields

Persisted, and surviving `kill -9` or a host restart:

- `schema_version` (currently `1`), `run_id`, `issue`
- `engine_sha`, `engine_branch`: which engine graded the run
- `stage_statuses`, `current_iteration`, `self_heal_count`
- `scope_manifest_hash`, `cost_ledger_pointer`, `claim_lease_id`
- `plugin_state`: per-plugin data, keyed by plugin name
- `updated_at`: UTC ISO-8601 timestamp

The resume decision and the liveness check also read a `status` field. `init_state` does not write it, so a newly created state file reads as `fresh_start` until a status is set.

Reconstructed on resume by each plugin's init or by core init, and not persisted: values such as `git_diff`, `repo_hash`, `env_snapshot`, and `router_recommendations`.

## Advanced

_Newcomers can skip this section._

- **Contract:** ADR-021 defines the resume contract. `current_iteration` is persisted explicitly, which fixes a gap in the legacy resume.
- **Engine identity:** ADR-023 freezes the engine per run, so `engine_sha` and `engine_branch` cannot be recovered later from `git log`. `init_state` records them at creation (#1791).
- **Checked write:** `init_state` reads both pipeline stages' exit codes (`jq` and `atomic_write --bak`) and also checks that the file is non-empty. Without this, a failed write would look like success and leave nothing to resume from (#1773).
- **Corruption recovery:** `get_state_field` runs `validate_json` first to validate the file and attempt recovery from the `.bak` copy. It suppresses that check's output so read-only callers are not flooded with warnings.
- **Locking:** `set_state_field` goes through `locked_state_update` in `core/state/atomic.sh`.
- **Liveness is positive evidence:** `zbuild_run_is_live` answers "is a process still working here?" and never "is destroying this safe?". Callers that act irreversibly, such as reclaiming a dead run's worktree, must apply their own safety guard to the artifact they touch.
- **UTC parsing:** `_zbuild_iso8601_to_epoch` handles both GNU and BSD `date` and interprets the timestamp as UTC in both branches (#299). Unparseable input yields epoch 0, so the age looks huge and the run reads as stale, not fresh.
- **Staleness threshold:** `zbuild_run_is_live` and `get_resume_recommendation` apply the same 24-hour limit.

_See docs/DOC-STYLE.md for the full prose standard._
