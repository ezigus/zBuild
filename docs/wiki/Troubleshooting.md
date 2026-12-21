# Troubleshooting

This page is for when zBuild does not install, does not start, or a run stops before it finishes. Work down it in order: most problems are found in the first two steps.

## Step 1: run the doctor

```bash
zbuild doctor
```

This checks that the software zBuild needs is installed and set up (Bash 5.3 or later, `claude`, `gh`, `jq`, `sqlite3`, and others). Fix anything it flags before digging deeper — most setup problems show up here.

## Step 2: check the common issues list

**`command not found: zbuild`**
`~/.local/bin` isn't on your `PATH`. Add this to your shell profile and restart your terminal:
```bash
export PATH="$HOME/.local/bin:$PATH"
```

**Bash version error**
macOS ships with Bash 3.2, which is too old. Install Bash 5.3 or later:
```bash
brew install bash
```
Then make sure the new Bash appears first on your `PATH`.

**Timeouts don't seem to fire (macOS)**
macOS doesn't include `gtimeout`. Install it with:
```bash
brew install coreutils
```
See [[Installation]] for the full macOS setup checklist.

**`flock` missing**
The local-filesystem claim backend requires `flock`:
```bash
brew install flock        # macOS
apt install util-linux    # Debian / Ubuntu
```

## Step 3: read the status comment

A run keeps a status comment on its issue up to date. When it stops, the comment says why: which stage did not finish, or what is still open and which stage it waits on. A run that stops for a question waits for you to **edit the issue's text**; then run it again.

## Step 4: inspect the run

If you need more than the comment says:

**Watch it live:**
```bash
zbuild --attach <run_id>
```

**Read the event log** — every action zBuild takes is recorded here:
```
~/.zbuild/repos/<owner>/<repo>/issues/<issue>/runs/<run_id>/events.jsonl
```

A run started with `--goal` keeps its folder under `~/.zbuild/repos/<owner>/<repo>/goals/`; one with neither, at `~/.zbuild/state/runs/<run_id>/`.

**Read the pipeline state** — which stage the run reached:
```
~/.zbuild/repos/<owner>/<repo>/issues/<issue>/runs/<run_id>/pipeline-state.json
```

A `latest` symlink, `~/.zbuild/state/latest`, always points at the most recent run, so you can also use:
```
~/.zbuild/state/latest/events.jsonl
```

## Step 5: resume an interrupted run

If a run stopped in the middle, you can pick it up where it left off:

```bash
zbuild pipeline status            # show what would resume, and from where
zbuild --resume-latest            # resume the newest run
zbuild --resume <run_id>          # resume a specific run
zbuild pipeline resume --run-id <id> --force   # override an abort status
```

## Step 6: clean up stale artifacts

Old branches, state files, and temporary directories can accumulate. Clean them up:

```bash
zbuild cleanup            # dry-run: shows what would be removed
zbuild cleanup --apply    # actually remove it
```

---

## Advanced — diagnosing cycles and engine internals (newcomers can skip)

### A loop ran out of rounds

A **loop** runs its stages round after round until nothing open waits on any of them, up to a number of rounds. Out of rounds, `on_max` decides: `halt` ends the run, `continue` lets it go on. Look for these events in `events.jsonl`:

- `cycle.unconverged` — the loop ran out of rounds, with the reason.
- `cycle.member.skipped` — a stage was skipped because nothing waited on it.
- `stage.retry` / `stage.retry.refused` — a try was run again, or not, because it made no progress.

See [[mechanics/convergence]].

### Reading the event log

The event log, `events.jsonl` in the run's folder (`~/.zbuild/repos/<owner>/<repo>/issues/<issue>/runs/<run_id>/`), records every event of the run in order. Each line is a JSON object. You can filter it with `jq`:

```bash
# Show only stage events
jq 'select(.type | startswith("stage."))' \
  ~/.zbuild/state/latest/events.jsonl

# Show how each stage ended
jq 'select(.type == "stage.complete") | .data' \
  ~/.zbuild/state/latest/events.jsonl
```

See [[mechanics/event-bus]] for the full event schema.

### Diagnosing CI stage timeouts

Stage timeouts surface as a non-zero exit code from the pipeline stage, but the
_reason_ (turn count exhausted, wall-clock budget hit, SIGTERM mid-call vs
mid-emit) is only visible in the Claude session transcript — not in the stage
return code or raw output.

**Local runs:** read the transcript directly from the Claude CLI's project
directory:
```
~/.claude/projects/<repo-slug>/<session-id>.jsonl
```
Each line is a JSON object. Look for `turn_count`, elapsed-time fields, and
whether the final assistant turn was cut off mid-emission.

**CI runs (any outcome):** download the `pipeline-artifacts-issue-N-<run-id>`
zip from the GitHub Actions run summary. Every session the CLI wrote during the
job is bundled, encrypted, at the top of the artifact:
```
pipeline-artifacts-issue-N-<run-id>/
  claude-transcripts.tar.gz.enc
```
Decrypt with the repo secret `ZBUILD_TRANSCRIPT_KEY` (the value lives only in
the GitHub secret and in the operator's local copy — never in the repo):
```
export ZBUILD_TRANSCRIPT_KEY="$(cat ~/.zbuild/transcript.key)"   # not a literal — it would land in shell history
openssl enc -d -aes-256-cbc -pbkdf2 -iter 200000 \
  -pass env:ZBUILD_TRANSCRIPT_KEY -in claude-transcripts.tar.gz.enc | tar -xz
```
which yields `<encoded-cwd>/<session-id>.jsonl`, one file per model call. To
find the call for a stage, match the session's first record (it holds the
prompt, which opens with the stage banner, e.g. `ZBUILD BUILD — iter 3/10`)
against the `model.route` / `loop.iteration` timestamps in `events.jsonl`.

The collect step runs on success, failure, AND cancellation (a 6-hour GitHub
kill is `cancelled`, so a `failure()`-only step misses exactly the runs that
need it). The job log lists every transcript found with its size; "collected 0"
means the CLI wrote no session, which is itself a finding. If the secret is not
set on a public repository the step collects nothing and says so in a warning:
```
openssl rand -hex 32 | tee ~/.zbuild/transcript.key | gh secret set ZBUILD_TRANSCRIPT_KEY
```
JSONL is not redacted before upload — the encryption is the access control that
stands in for redaction (the claude process carries the OAuth token in its
environment, so a transcript can contain it).

**Key distinction:** the 300 s wall-clock budget and the per-stage turn cap
are separate limits. A timeout that hits the turn cap looks different from one
that hits the wall clock — the difference is only visible in the transcript.
