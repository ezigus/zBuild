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

The engine dispatches it with `test_author_run <stage_id> <state_file>`. It needs no arguments of its own: it finds the acceptance contract from earlier stage output by what the output contains, then writes assertions into the repository's test folders.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| tier_default | T2 (set in `config.tier_default`; the manifest field is empty) |
| entry point | `plugins/agent/test-author/plugin.sh` (`test_author_run`) |

**Inputs.** The acceptance contract from an earlier stage, found by content (`earlier_acceptance_contract`), and the target paths for tests. The prompt carries each SPEC's id, status, text, parts and tag. It carries no diff, no build summary and no implementation: an author that reads the code describes the code.

**What each SPEC status asks of its test.**

| Status | Required test behavior |
|---|---|
| code (default) | Fails on the code from before the change, passes after |
| no-code | Passes after the change; need not fail before |
| done | Passes after the change; the old code already did this |
| doc | No test is written; issue-acceptance reads it |

**Outputs.** Test files carrying each SPEC's tag, and a contract-3 result written on every exit path. The stage exits 0 when its result file is on disk and 1 when it failed.

**Result without work.** The stage passes with a reason, and writes nothing, when there is no acceptance contract or when no SPEC needs a test.

**Events emitted.** `test_author.no_contract` (reason `no_design` or `no_specs`) and `test_author.stale_tags_dropped` (count).

## Advanced

_Newcomers can skip this section._

- **ADRs.** ADR-069 (acceptance tests, including §3 on what is unclear being the design's, and §4 on doc SPECs), ADR-054 (result contract and the binary exit code), ADR-068 §1 (finding ids use the TAFND code).
- **Superseded checks.** Existing assertions the design lists as made wrong by the change are updated to the new behavior, keeping their tags. They are the only foreign tags test-author may edit (#2243). No other stage may edit them.
- **Stale tags.** Tags left from an earlier design of the same issue are stripped, only on lines this branch added (#2520). A tag is stale only if its id starts like one of the contract's, so brackets such as `[UTF-8]` are left alone.
- **Self-checks.** The stage checks its assertions against their SPECs (#2370), runs the changed test files on the old code (#2445), reads the pre-change copy of the code through `judge_base_dir_v`, and flags assertions that name no SPEC and test what none asks for (#2575).
- **Sourcing.** `plugin-bootstrap.sh` supplies helpers only. The plugin sources the event bus and `core/router/route.sh` itself; without them every dispatch wrote `disposition=unavailable` and no assertion was authored (#2060).
- **Stage independence.** The plugin never names another stage's output; it uses `scripts/lib/earlier-output.sh` (ADR-067 §1, #2364).
- **Note on source.** The source supplied was truncated at 12,000 bytes, so details of the model call, result writing and the lib files (`record.sh`, `before-run.sh`, `unasked.sh`, `result.sh`, `records.sh`) are not covered here.

_See docs/DOC-STYLE.md for the full prose standard._
