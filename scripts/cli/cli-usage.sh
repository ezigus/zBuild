# cli-usage.sh — the CLI's usage text. Moved from scripts/zbuild (move only); sourced by it.

usage() {
    cat <<EOF
zBuild ${VERSION} — plugin-based framework for autonomous AI agent delivery pipelines.

Usage:
  zbuild <command> [args...]
  zbuild --resume <run_id>    Resume a specific interrupted run by run_id
  zbuild --resume-latest      Resume the most recent interrupted run
  zbuild --attach <run_id>    Attach to (tail) the event log for a running pipeline

Commands:
  --version, version     Print version (semver from the VERSION file; sha/branch
                         from the running engine's install record, or its checkout)
  upgrade --from <dir>   Re-run install.sh from a source clone (pulls main first)
  upgrade --tag <vX>     Fetch a release tarball by tag, verify checksum/signature
                         BEFORE applying, then install (refuses on tamper)
  --help, help, -h       Show this help
  status                 Show pipeline status (Phase 0 stub — JSON only)
  status-comment         Re-attach the live run-status issue comment to a run (#2131):
                         --run <run_id> | --state-dir <dir>  [--once]
  plugin list            List discovered plugins
  doctor                 Validate install and configuration (bash>=5, claude, gh, sqlite3, etc.)
  pipeline start         Start a pipeline (--issue <N>|--goal "<text>") [--dry-run]
                         [--platform-override <p>]
                         [--no-resume]     Recreate instead of reusing the prior
                                           run's work (default: resume, #2225).
                         [--dev-engine]    Permit running an engine install.sh
                                           did not install, such as a checkout,
                                           even inside the target repo (ADR-023).
                                           Local debugging only: edits to core/,
                                           scripts/lib/ or plugins/ mid-run will
                                           affect this run's later stages.
                         [--mcp-server <url>]... [--mcp-transport stdio|sse]
                         [--mcp-timeout <seconds>]
  pipeline resume        Resume most recent interrupted/in_progress run
                         [--run-id <id>] [--from-stage <stage>] [--force]
                         [--dev-engine]
  pipeline status        Show resume recommendation for the current state file
                         [--run-id <id>]
  cleanup                Prune stale run artifacts: zbuild/issue-* and
                         zbuild/state/issue-* branches, whole job folders
                         (--state-dirs reclaims runs/<id>/ entirely, not just
                         the state JSON inside it), per-stage
                         scratch, zb-applycheck-* stashes, leaked zbuild tmpdirs
                         (ZBUILD_TMPDIR_PATTERNS in lib/cleanup.sh) and the
                         event bus's stale ephemeral-events/<pid>, orch pool
                         dirs, and the content cache. The MEMORY store is never
                         reclaimed — it is agnostic to the issues it supports.
                         --worktrees reclaims dead-run worktrees (opt-in, never
                         part of the default set; honours --age-days, so use
                         --age-days 0 to reclaim a run that died today).
                         [--branches] [--state-dirs] [--stashes] [--tmpdirs]
                         [--scratch] [--state-branches] [--orch-pools] [--cache]
                         [--pgroups]
                         [--remote]
                         [--worktrees]
                         Retention is one number (--age-days, default 7) on two
                         clocks: targets keyed to an ISSUE (branches,
                         state-branches) age from the issue's CLOSE, because they
                         are live work while it is open; everything else ages
                         from last touch. An issue whose state cannot be
                         established is kept, never pruned.
                         --remote scopes --state-branches to ORIGIN instead of
                         the local clone. This is the scope that matters in CI,
                         where every runner is fresh and has no local state
                         branches at all (#1632).
                         [--dry-run|--apply|--force]
                         [--age-days N]    (default 7; see the two clocks above)
                         [--age-hours N]   (stashes + tmpdirs; default 1)
                         [--restore-stash <N> --apply]  (pop a zb-applycheck stash
                                                          to working tree, then drop)
                         [--quiet]
                         Default: dry-run, all categories.
  clean                  Invoke the teardown plugin for a completed run (ADR-054 §7).
                         Requires a target selector: --run-id <id>.
                         --dry-run    Emit teardown.dry_run.would_clean events; no
                                      hooks are invoked (ZBUILD_CLEAN_DRY_RUN=1).
                         --purge      Set ZBUILD_TEARDOWN_SCOPE=purge (default:
                                      release). purge deletes persisted artifacts
                                      and staging trees — operator-only; unreachable
                                      from any normal pipeline run.
                         --run-id <id>  Target a specific completed run.
                         Note: --older-than / --state bulk selectors are planned
                         but deferred to #1632 (cron integration).
  release                Cut a release: compute version, generate per-issue
                         release notes, update CHANGELOG.md, stamp VERSION, tag,
                         and publish the GitHub release.
                         [--dry-run] [--major|--minor|--patch] [--force] [--ship] [--yes] [--milestone <name>]
  vision init            Create or update the project vision document (ADR-049).
                         Default output: .zbuild/vision.md
                         [--blank]              Write a minimal conforming skeleton (no LLM)
                         [--condense]           Condense the existing vision to ≤300 words
                         [--output <path>]      Override the output file path
  docs generate <spec>   Generate a wiki page for a plugin or mechanic (DOC-D2).
                         <spec> is 'plugin:<id>' or 'mechanic:<name>'.
  docs generate --all    Generate wiki pages for every plugin and mechanic (DOC-D3).
  docs publish           Regen pages, refresh README, push docs/wiki to .wiki.git (DOC-F).
                         Flags: --dry-run | --regen-only | --wiki-only | --version <v>.

Session flags (shortcuts):
  --resume <run_id>      Shorthand for: pipeline resume --run-id <run_id>
                         Exports ZBUILD_RESUME_RUN_ID for the runner.
  --resume-latest        Reads run_id from state/pipeline-state.json and resumes it.
  --attach <run_id>      Tails state/events.jsonl filtered to the given run_id.

MCP flags (pipeline start):
  --mcp-server <url>     MCP server URL to connect to (repeatable for multiple servers).
                         Exported as ZBUILD_MCP_SERVERS (newline-delimited).
  --mcp-transport <type> Transport type: stdio or sse.
                         Exported as ZBUILD_MCP_TRANSPORT (consumer defaults apply when unset).
  --mcp-timeout <secs>   Positive integer; connection timeout in seconds.
                         Exported as ZBUILD_MCP_TIMEOUT (consumer defaults apply when unset).

See https://github.com/ezigus/zBuild/issues for the migration backlog.

Documentation:
  docs/KEEPERS.md        Behaviors preserved from shipwright
  docs/ARCHITECTURE.md   System view and plugin contract
  docs/adr/              Architecture decisions
EOF
}
