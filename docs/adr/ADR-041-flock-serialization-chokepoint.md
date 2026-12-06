# ADR-041: flock as the serialization chokepoint

**Status:** Accepted (2026-06-28); amended 2026-12-06 (#2677: a short event line takes no lock)
**Issue:** #1154 (EPIC #1129)
**Related:** ADR-004 (redaction chokepoint — the precedent pattern), ADR-005 (claim-coordinator: flock for label leases, and the required-tool justification), ADR-035 (orchestrator run-state isolation), ADR-039 (parallel stage groups — concurrent emitters)

## Context

zBuild has several places that must serialize concurrent access to a shared
resource: the claim-coordinator's label leases (ADR-005), the event-bus
`events.jsonl` append, the event-bus SQLite mirror (#1153), and state-file
read-modify-write (`core/state/atomic.sh` `locked_state_update`). EPIC #1129's
parallel stage groups (ADR-039) add genuinely concurrent event emitters, raising
the cost of getting this wrong.

`flock` is already the primitive zBuild uses for this, and it is a **required**
installed tool (install.sh hard-requires it; ADR-005 explains why). But there was
no policy making it *the* sanctioned mechanism, so serialization risked being
reinvented ad-hoc — fixed `sleep`s, bare lockfiles without `flock`, or leaning on
a tool's *internal* locking (e.g. SQLite `busy_timeout`, where the tool — sqlite3
— is merely *optional*, and the lock contention manifested as the flaky tail
latency in #1153/#1149).

## Decision

**`flock` is the serialization chokepoint.** Any critical section or concurrent
write to a shared resource MUST be serialized with `flock` (guarded by
`zbuild_has_flock` with a best-effort fallback), not with `sleep`-based timing,
unsynchronized writes, or reliance on an *optional* tool's internal locking when
`flock` can serialize deterministically.

Corollaries:
- Independent resources use **distinct lock files** so an optional/best-effort
  writer never blocks an authoritative one (e.g. the event-bus SQLite mirror
  uses `events.db.lock`, separate from `events.jsonl.lock`, so the mirror can
  never stall the source-of-truth jsonl append — #1153).
> **Amended 2026-10-24 ([ADR-065](ADR-065-process-budget.md) §5).** The event-bus SQLite mirror, the example
> in the two corollaries below, had no reader and was removed; `events.jsonl` and its lock are the
> event bus's only writer. The rule and both corollaries stand for any other writer.

- A **best-effort** writer (e.g. the unread event-bus SQLite mirror) acquires
  its lock NON-BLOCKING (`flock -n`) and SKIPS the write on contention rather
  than waiting — so a high-frequency emitter (parallel members, kill-timing
  tests) pays zero added latency and a dropped row is harmless (#1153). An
  **authoritative** writer may use a bounded wait (`flock -w N`) and must fail
  soft on timeout (never abort the caller).

## Consequences

- Serialization is deterministic and uses a required tool, rather than
  probabilistic (a tool's internal busy-retry) or timing-based (`sleep`).
- One discoverable convention; new code has a clear answer for "how do I make
  this safe under concurrency."
- Authoritative serialization is deterministic (no probabilistic busy-retry);
  best-effort writers use non-blocking acquire so they add no latency under
  contention (they skip instead) — important for high-emit-rate paths (#1153).
- `flock` remains a hard install prerequisite (ADR-005); the best-effort
  fallback keeps non-flock environments functional but unserialized.

## Implementation Notes (EPIC #1129, executed in #1153)

- Call sites following this policy: ADR-005 label leases; `eb_emit_event` jsonl
  append (`core/event-bus/event-bus.sh`, #1153; its SQLite mirror is gone, ADR-065 §5); state writes
  (`core/state/atomic.sh`); the parallel orchestrator's parent-serial state
  writes (ADR-039 / #1131).
- Anti-patterns to reject in review: synchronizing via `sleep`; concurrent
  unsynchronized appends/writes to a shared file or DB; depending on
  `sqlite3 busy_timeout` for write serialization where a `flock` is available.

## Amendment 2026-12-01 (#2675) — the record store has no unlocked fallback (withdrawn 2026-12-02, #2677: below)

The shared record store (ADR-077, `scripts/lib/record-store.sh`) takes `<store>.lock` with flock and has no best-effort fallback: without flock it writes nothing and says flock is required, because an unlocked write could mint one id twice, which ADR-077 §4 forbids. flock is required software; #2688 will enforce the list at start and remove the other fallbacks this ADR's Decision describes, amending it then.

## Amendment 2026-12-02 (#2677) — a stage's records file takes no lock

The 2026-12-01 amendment is withdrawn with the shared store. Each stage keeps its own records file, which only that stage writes (ADR-077 §5), so no two writers share it: a write is one jq and one mv, `<file>.tmp` beside the file moved over it, with no lock. A plugin run as several stages at once writes one file per stage. #2688 still makes flock required software for the locks that remain. Enforced by `tests/unit/record-file-test.sh` F6 (a write is one jq and one mv, no flock).

## Amendment 2026-12-06 (#2677) — a short event line takes no lock

An event line under 1,000 bytes is appended to `events.jsonl` with no lock: an append to a file opened for appending lands whole when it is one write, and bash's `echo` writes through a buffer of at least 1 KiB, so a line that short is one write. A line of 1,000 bytes or more can be two writes, and still takes `events.jsonl.lock` (ADR-065 §5). Enforced by `tests/unit/event-bus-emit-cost-test.sh` E1 (a short line starts nothing; a line of 1,000 bytes takes the lock once) and `tests/unit/event-bus-concurrency-test.sh` (lines just under and well over the limit, from twelve writers at once, none lost or torn).

## References

- [ADR-004 — redaction chokepoint](ADR-004-redaction-chokepoint.md)
- [ADR-005 — claim-coordinator](ADR-005-claim-coordinator.md)
- [ADR-035 — orchestrator run-state isolation](ADR-035-orchestrator-run-state-isolation.md)
- [ADR-039 — parallel stage groups](ADR-039-parallel-stage-groups.md)
