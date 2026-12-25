# redaction-chokepoint

Text that zBuild sends to a language model goes through one shared function that replaces private file paths with a placeholder. It helps plugin authors and project owners keep the names of private files out of model prompts.

## How to use

A plugin that talks to a model must list the redaction core module in its manifest:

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

The arguments are `<input_file> <output_file> <scope_manifest_path> [allowlist_csv] [cycle_id]`. Use the redacted output file, not the input, when building a model request.

## Reference

- **Defined in:** `core/redaction/scope-redaction.sh`
- **Entry point:** `apply_scope_redaction <input_file> <output_file> <scope_manifest_path> [allowlist_csv] [cycle_id]`
- **Return codes:** `0` means success. `2` means an error, such as missing arguments, a missing input file, an unwritable output, a private-path library that cannot be loaded, or a failed redaction pass. The function header also reserves `1` for a fail-closed refusal, but the current function body has no path that returns it.
- **What it changes:** each private path written in the text is replaced with `<private>`, including inside code fences. The private list comes from `scripts/lib/private-paths.sh` (the engine's list plus the template's and the repository's). Other words and paths are left as they are.
- **Path matching:** text is scanned for path-like tokens made of letters, digits and `. _ / ~ -`. A pattern ending in `/` matches as a directory prefix. A pattern containing `/` elsewhere matches the full relative path. A pattern with no `/` matches the file name. `*` and `?` match within one path segment. A token that begins with the repository root is compared relative to it.
- **Unused arguments:** `scope_manifest_path` and `allowlist_csv` are accepted and ignored.
- **Cycle:** `cycle_id` defaults to `0`.
- **Event:** emits `redaction.applied` with `input`, `output`, `size_before`, `size_after`, `redactions` (the number of paths replaced) and `cycle`.
- **Idempotent:** the function is designed so that already-redacted text can safely pass through it again.
- **Repository root:** taken from `ZBUILD_REPO_ROOT`, otherwise from `git rev-parse --show-toplevel`.

## Advanced

_Newcomers can skip this section._

- **ADR-004** defines this as the single chokepoint for model-bound text. A plugin that invokes a model directly, bypassing it, is a bug.
- Since #2379, scope no longer decides what a stage is shown: every stage sees every file except private ones. Paths outside the scope are no longer wrapped or labelled.
- The function redacts paths that appear in the text it is given. It does not itself control which files a process can open.
- To stay within the process budget (ADR-065), the shell reads file sizes (`_redact_size_v`), using `wc -c` only for files holding a NUL byte. The redaction count comes from the same `awk` pass that writes the output.
- The library is sourced, so it inherits the caller's `pipefail` settings and does not set its own. A load guard (`_ZBUILD_REDACTION_LOADED`) makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
