# claim-coordinator-github-labels

The claim coordinator stops two zBuild runs from working on the same GitHub issue at once. It marks an issue with a shared `zbuild:claimed` label while a run works on it, and refuses any other run that finds the label already there.

## How to use

This is the default claim coordinator (ADR-005), so no setup is needed. The engine claims the issue when a run starts and releases it when the run ends.

If a run dies and leaves the label behind, the next run is refused and told how to clear it:

```bash
gh issue edit <issue> --remove-label zbuild:claimed
```

To test without GitHub, keep the labels in a local folder:

```bash
export ZBUILD_CLAIM_BACKEND=local-fs
export ZBUILD_CLAIM_STORE=/tmp/claims
```

## Reference

| Field | Value |
|---|---|
| kind | `claim-coordinator` |
| version | 0.1.0 |
| tier_default | none (no model is called) |
| label | `zbuild:claimed` |

The manifest's `hooks`, `requires`, `inputs` and `outputs` fields are not listed here because they were not part of this page's source data.

Environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `ZBUILD_CLAIM_BACKEND` | `gh` | `gh` talks to GitHub; `local-fs` keeps labels in files, for tests |
| `ZBUILD_CLAIM_STORE` | none | Folder for `local-fs`; required with that backend (`<issue>/labels.txt`) |
| `ZBUILD_CLAIM_FLOCK_TIMEOUT_SEC` | `5` | How long `local-fs` waits for its lock |
| `ZBUILD_CLAIM_RACE_WINDOW_S` | `120` | Seconds of earlier claim notes that count in a race; a value that is not a plain number of seconds falls back to 120 |
| `ZBUILD_CLAIM_MACHINE_ID` | hostname | Names this machine in the holder string outside CI |

Behavior:

- **Claim:** adds the label and, if the repository lacks it, creates it once. The result is JSON. A refused claim returns `{"acquired": false, "holder": "<who>"}` and prints a message on stderr.
- **Holder:** read from the newest run-status comment on the issue.
- **Holder string:** in CI, the Actions run URL; elsewhere, `run_id=… machine=… pid=…`.
- **Release:** removes the label and this run's claim notes. If a note cannot be removed, a message on stderr says a run claiming within the race window may be refused.

## Advanced

_Newcomers can skip this section._

- **Concurrent claims (ADR-005 §4, #2534):** two runs that read the issue at the same moment both add the label. After adding it, each run posts a comment ``concurrent claim by `<holder>` `` and reads all such notes back once. The note GitHub timed first wins, with the lower comment id breaking ties. Only notes from `github-actions[bot]` or from an `OWNER`, `MEMBER` or `COLLABORATOR` count, and only those from the race window before this run's note onward.
- **Losing a race:** the losing run edits its note to ``not started — concurrent claim: `<winner>` was first``. If it cannot edit the note, it deletes it. If neither works, it warns on stderr. It also takes back the label it added.
- **Lost replies:** if adding the label fails but the request reached GitHub, the plugin reads the labels back. A label there now is this run's, because the issue was clear when read.
- **Repository:** every label call and the holder reader use the same repository: `GITHUB_REPOSITORY` if set, otherwise the one from `origin`.
- **Watchdog:** every `gh` call runs through `rsc_gh` from `scripts/lib/run-status-comment.sh`, bounded by `ZBUILD_STATUS_COMMENT_GH_TIMEOUT`, so a hung `gh` cannot block the exit path and leave the label behind.
- **`local-fs` backend:** label additions and removals are serialized with `flock`; plain label reads take no lock. It never creates files when `ZBUILD_CLAIM_STORE` is unset (#2663).
- **Sourced library:** it inherits the caller's `pipefail` and sets no shell options of its own.
