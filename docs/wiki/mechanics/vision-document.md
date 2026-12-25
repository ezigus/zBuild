# vision-document

A vision document is a short file that says what your project is for, so zBuild knows what it is building toward. By default zBuild requires one in every repository it works on.

## How to use

Put your vision in `.zbuild/vision.md` at the root of your repository. It is the only location zBuild looks at, because zBuild never guesses at a repository's own layout.

Keep the body under or at 300 words. YAML frontmatter, headings, and blank lines do not count toward the cap.

```markdown
# Vision

We are building a CLI that turns GitHub issues into reviewed pull requests.
It is for small teams who want automated delivery without giving up review.
```

To check a document from a shell, replace both paths with your own:

```bash
source /path/to/zbuild/scripts/lib/vision.sh
path="$(load_vision_doc /path/to/your/repo)" && validate_vision_doc "$path"
```

If the document is over the cap, run `zbuild vision init --condense` to reduce it.

To choose a gate mode for your current shell session, set the environment variable:

```bash
export ZBUILD_VISION_GATE=warn
```

Or set it persistently in `.zbuild/config.yaml`:

```yaml
vision:
  gate: warn
```

## Reference

Defined in `scripts/lib/vision.sh`, a source-only library with no side effects on load.

| Function | Behavior |
|---|---|
| `load_vision_doc [repo_root]` | Looks for `.zbuild/vision.md` under `repo_root` (default: current directory). Prints the path under that root and returns 0; prints nothing and returns 1 if absent. |
| `validate_vision_doc <path>` | Checks the document and prints each problem on stderr. Returns 0 if valid, 1 on any violation or a missing file. |
| `vision_gate_mode` | Prints the admission-gate mode: `off`, `warn`, or `enforce`. |

Validation checks:

- **Word cap:** body text may not exceed 300 words. Blank lines, heading lines (starting with `#`), and YAML frontmatter are not counted.
- **Frontmatter:** an optional block delimited by `---` fences, recognized only when the very first line of the file is `---`. A `---` anywhere else is a horizontal rule and does not hide body text.
- **Unterminated frontmatter:** an opening `---` with no closing fence is an error, so a truncated document cannot pass with a word count of 0.

Gate mode precedence, highest first:

1. `ZBUILD_VISION_GATE` environment variable.
2. `vision.gate` in `.zbuild/config.yaml`.
3. Built-in default: `enforce`.

`off` means a vision document is not required. Any unrecognized value resolves to `enforce`.

## Advanced

_Newcomers can skip this section._

- **ADR-049 (amended):** the vision lives in the repository's zBuild settings area (`.zbuild/vision.md`). zBuild runs from its install on any repository, so it does not search the repository's own layout; a `docs/VISION.md` there was not written for zBuild.
- **Fail-closed:** the default gate mode is `enforce`, and a misconfigured mode also resolves to `enforce`.
- **Stable return contract:** `validate_vision_doc` returns exactly 1 for any violation, never a raw error count, which could exceed the 0–255 return range and break callers that test for `rc=1`.
- **Config lookup:** `vision_gate_mode` reads config through `zbuild_config_get` only when that function is already loaded; otherwise an unset environment variable leads to the default.
- **No forks in counting:** words are counted with `read -ra` rather than a subshell, avoiding a per-line fork and format-specifier misreads of file content.

_See docs/DOC-STYLE.md for the full prose standard._
