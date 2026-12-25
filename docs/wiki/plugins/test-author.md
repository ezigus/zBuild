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

The engine dispatches it with `test_author_run <stage_id> <state_file>`. You don't pass it anything else: it finds the acceptance contract in earlier stage output by what that output contains, then writes assertions into the repository's test files.

## Reference

| Field | Value |
|---|---|
| kind | agent |
| version | 0.1.0 |
| hooks | not listed in this page's source data; the entry function is `test_author_run` |
| requires | not listed in this page's source data |
| inputs | the acceptance contract from an earlier stage |
| outputs | test files carrying each SPEC's tag, and a stage result file |
| tier_default | T2 (`config.tier_default`) |

**Inputs.** The contract is found by content (`earlier_acceptance_contract`). The prompt carries each SPEC's id, status, text, parts and tag, the test files that already hold the tag, and any existing checks the design says the change makes wrong. It carries no diff, no build summary and no implementation, because an author that reads the new code tends to describe the code.

**What each SPEC status asks of its test.**

| Status | Required test behavior |
|---|---|
| code (default) | Fails on the code from before the change and passes after it |
| no-code | Passes after the change; it need not fail before |
| done | Passes on the code from before the change and after it |
| doc | No test is written; issue-acceptance reads it |

**Outputs.** A contract-3 result is written on every exit path. The stage exits 0 when its result file is on disk and 1 when it failed.

**Passing without work.** The stage passes with a reason, and authors no tests, when there is no acceptance contract or when no SPEC needs a test.

**Events emitted.** These include `test_author.no_contract` (reason `no_design` or `no_specs`) and `test_author.stale_tags_dropped` (count).

## Advanced

_Newcomers can skip this section._

- **ADRs.** ADR-069 covers acceptance tests, including §3 (what is unclear to test-author is the design's) and §4 (doc SPECs). ADR-054 covers the result contract and binary exit code. Under ADR-068 §1, finding ids use the plugin's finding code (TAFND).
- **Superseded checks.** Existing assertions that the design lists as made wrong by the change are updated to the new behavior. These are the only foreign tags test-author may edit (#2243). Build cannot edit them, because test files are read-only to it.
- **Stale tags.** Tags left from an earlier design of the same issue are stripped, only on lines this branch added (#2520). A tag is stale only if its id is missing from the contract but starts like one of the contract's ids, so brackets such as `[UTF-8]` are left alone.
- **Self-checks.** The plugin loads helpers that check assertions against their SPECs (#2370), run the changed test files on the old code (#2445), and handle assertions that name no SPEC and test what none asks for (#2575). It reads the pre-change copy of the code through `judge_base_dir_v`.
- **Sourcing.** `plugin-bootstrap.sh` supplies helpers and artifact rendering only. The plugin sources the event bus and `core/router/route.sh` itself. Without them, every dispatch wrote `disposition=unavailable` and no assertion was authored (#2060).
- **Stage independence.** The plugin never names another stage's output; it uses `scripts/lib/earlier-output.sh` (ADR-067 §1, #2364).
- **Coverage of this page.** The source used for this page was truncated at 12,000 bytes and did not include the manifest, so the model call, result writing and the plugin's `lib/` files are not described in detail.

_See docs/DOC-STYLE.md for the full prose standard._
