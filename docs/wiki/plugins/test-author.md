# test-author

test-author is an agent plugin that writes the acceptance tests for a change from its SPEC before any code is built, so the tests state what was required rather than what the code happens to do.

## How to use

test-author runs as a stage in a zBuild flow, after the design stage has produced an acceptance contract and before build. Add it to a template `flow:` ahead of build:

```yaml
flow:
  - design
  - test-author
  - build
```

The engine dispatches it with `test_author_run <stage_id> <state_file>`. It needs no arguments of its own: it finds the acceptance contract in earlier stage output by what that output contains, then writes assertions into the repository's test folders.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| hooks | Not covered by the source used for this page; see the plugin's `manifest.yaml` |
| requires | Not covered by the source used for this page; see the plugin's `manifest.yaml` |
| tier_default | T2 (`config.tier_default`) |
| entry point | `plugins/agent/test-author/plugin.sh` (`test_author_run`) |

**Inputs.** The acceptance contract from an earlier stage, found by content (`earlier_acceptance_contract`). The prompt carries each SPEC's id, status, text, parts and tag, and names the test files that already hold that tag. It carries no diff, no build summary and no implementation: an author that reads the new code describes the code.

**What each SPEC status asks of its test.**

| Status | Required test behavior |
|---|---|
| code (default) | Fails on the code from before the change, passes after |
| no-code | Passes after the change; need not fail before |
| done | Passes on the code from before the change and after it |
| doc | No test is written; issue-acceptance reads it |

**Outputs.** Test files carrying each SPEC's tag, and a contract-3 result written on every exit path. The stage exits 0 when its result file is on disk and 1 when it failed.

**Nothing to author.** When there is no acceptance contract, or no SPEC needs a test, the stage authors no tests. It still writes a `pass` result that gives the reason.

**Events emitted.** These include `test_author.no_contract` (reason `no_design` or `no_specs`) and `test_author.stale_tags_dropped` (count).

## Advanced

_Newcomers can skip this section._

- **ADRs.** ADR-069 (acceptance tests, including §3 on unclear points belonging to the design, and §4 on doc SPECs), ADR-054 (result contract and the binary exit code), ADR-068 §1 (finding ids use the plugin's finding code).
- **Superseded checks.** Existing assertions that the design lists as made wrong by the change are updated to the new behavior. Only these foreign-tagged checks become editable for this purpose (#2243), and build cannot edit them because it is read-only on test files.
- **Stale tags.** Tags left from an earlier design of the same issue are stripped, only on lines this branch added (#2520). A tag is stale only if its id is not in the contract but starts like one of the contract's ids, so brackets such as `[UTF-8]` are left alone.
- **Self-checks.** The plugin includes checks of its assertions against their SPECs (#2370), a run of the changed test files on the old code (#2445), and a check for assertions that name no SPEC and test what none asks for (#2575).
- **Sourcing.** `plugin-bootstrap.sh` supplies helpers and artifact rendering only. The plugin sources the event bus and `core/router/route.sh` itself; without them every dispatch wrote `disposition=unavailable` and no assertion was authored (#2060).
- **Stage independence.** The plugin never names another stage's output; it uses `scripts/lib/earlier-output.sh` (ADR-067 §1, #2364).
- **Page coverage.** The source used for this page was truncated, so it does not describe the model call or the internals of the plugin's `lib/` files.

_See docs/DOC-STYLE.md for the full prose standard._
