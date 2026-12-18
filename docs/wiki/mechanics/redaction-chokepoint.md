# redaction-chokepoint

Every piece of text zBuild sends to a language model first passes through one function that blanks out private file paths, so a model never sees files the project wants kept out of its reach.

## How to use

Plugins do not call this by hand in normal use; they declare it in their manifest and the engine applies it. A plugin that talks to a model must list the redaction core module:

```yaml
requires:
  core: [redaction]
```

The registry refuses a `kind: agent` plugin that does not declare it.

To call the function directly from bash:

```bash
source core/redaction/scope-redaction.sh
apply_scope_redaction prompt.txt prompt.redacted.txt "" "" 3
```

The arguments are `<input_file> <output_file> <scope_manifest_path> [allowlist_csv] [cycle_id]`. Read the redacted output file, not the input, when building a model request.

## Reference

- **Defined in:** `core/redaction/scope-redaction.sh`
- **Entry point:** `apply_scope_redaction <input_file> <output_file> <scope_manifest_path> [allowlist_csv] [cycle_id]`
- **Return codes:** `0` success; `1` fail-closed refusal; `2` I/O error (missing arguments, missing input file, unwritable output, or the private-path list cannot be loaded).
- **What it changes:** every private path in the text is replaced with `<private>`, code fences included. The private list comes from `scripts/lib/private-paths.sh` (the engine's list plus the template's and the repository's). Nothing else in the text is altered.
- **Path matching:** text is scanned for path-like tokens. A token matches a private pattern as a directory prefix (pattern ending in `/`), a full relative path (pattern containing `/`), or a bare file name (pattern with no `/`). `*` and `?` match within one path segment. A token that begins with the repository root is compared relative to it.
- **Unused arguments:** `scope_manifest_path` and `allowlist_csv` are accepted for compatibility and ignored.
- **Event:** emits `redaction.applied` with `input`, `output`, `size_before`, `size_after`, `redactions` (the count of paths replaced) and `cycle`.
- **Idempotent:** running it on already-redacted text changes nothing.
- **Repository root:** taken from `ZBUILD_REPO_ROOT`, otherwise `git rev-parse --show-toplevel`.

## Advanced

_Newcomers can skip this section._

- **ADR-004** defines this as the single chokepoint for model-bound text. A plugin that invokes a model directly, bypassing it, is a bug.
- Since #2379, scope no longer decides what a stage is shown: every stage sees every file except private ones. Paths outside the scope are no longer wrapped or labelled.
- Sizes are read by the shell (`_redact_size_v`), falling back to `wc -c` only for files holding a NUL byte, and the redaction count comes from the same `awk` pass that writes the output, to stay within the process budget (ADR-065).
- The library is sourced, so it inherits the caller's `pipefail` settings and does not set its own. A load guard (`_ZBUILD_REDACTION_LOADED`) makes repeated sourcing a no-op.

_See docs/DOC-STYLE.md for the full prose standard._
