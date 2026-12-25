# redaction-chokepoint

zBuild is built to send all text bound for a language model through one function that replaces private file paths with `<private>`. It helps plugin authors and maintainers keep those paths out of model prompts.

## How to use

A plugin that talks to a model lists the redaction core module in its manifest:

```yaml
requires:
  core: [redaction]
```

The registry refuses a `kind: agent` plugin that does not declare it.

To call the function directly from bash, run this from the repository root:

```bash
source core/redaction/scope-redaction.sh
apply_scope_redaction prompt.txt prompt.redacted.txt "" "" 3
```

Build the model request from the redacted output file, not from the input.

## Reference

- **Defined in:** `core/redaction/scope-redaction.sh`
- **Entry point:** `apply_scope_redaction <input_file> <output_file> <scope_manifest_path> [allowlist_csv] [cycle_id]`
- **Return codes:** `0` means success. `2` means an I/O or setup error, such as missing arguments, a missing input file, an unwritable output or a private-path list that cannot be loaded. The function's header comment also lists `1` (fail-closed refusal), but the function body has no path that explicitly returns it.
- **What it changes:** private paths in the text, including those inside code fences, are replaced with `<private>`. The private list comes from `scripts/lib/private-paths.sh` (the engine's list plus the template's and the repository's).
- **What it does not do:** it matches path strings only. It does not detect or remove the contents of a private file that appear in the text, and it does not control which files a model can open.
- **Path matching:** the text is scanned for path-like tokens. A pattern ending in `/` matches as a directory prefix, a pattern containing `/` matches a full relative path, and a pattern with no `/` matches a bare file name. `*` and `?` match within one path segment. A token that begins with the repository root is compared relative to it.
- **Unused arguments:** `scope_manifest_path` and `allowlist_csv` are accepted and ignored.
- **Event:** emits `redaction.applied` with `input`, `output`, `size_before`, `size_after`, `redactions` (the number of paths replaced) and `cycle`.
- **Repository root:** taken from `ZBUILD_REPO_ROOT`, otherwise from `git rev-parse --show-toplevel`.

## Advanced

_Newcomers can skip this section._

- **ADR-004** defines this as the single chokepoint for model-bound text. A plugin that invokes a model directly, bypassing it, is a bug.
- Since #2379, scope no longer decides what a stage is shown. Every stage sees every file except private ones, and paths outside the scope are no longer wrapped or labelled.
- The function is designed to be idempotent, so already-redacted text can pass through it again.
- To stay within the process budget (ADR-065), the shell reads file sizes itself (`_redact_size_v`) and falls back to `wc -c` only for files holding a NUL byte. The same `awk` pass writes the output and counts the redactions.
- The library is sourced, so it inherits the caller's `pipefail` settings and does not set its own. A load guard (`_ZBUILD_REDACTION_LOADED`) makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
