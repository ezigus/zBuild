## build — pass

- changed no file

- over 1 pass(es), 1 iteration(s)
- answered: RLREDTEAM-1: wrong — it does not block, and the version-format guard predates this change. The design's lock covers the read-check-write, and the idempotency check only applies to numeric versions. Widening the accepted version strings is not a step in the design.
- answered: RLCORRECTNESS-1: wrong — the leftover temp file after a `mktemp` or write failure behaves as it did before this change, and the design does not ask for cleanup. The lock fd closes when the process exits, so the lock is not held after the failure.
- answered: RLSRE-1: not mine — design must decide whether an unlocked write caused by `git rev-parse` failing in a real checkout needs a warning. The design decided that no git dir means an unlocked write, with no warning, and the same for no flock. Telling "not in a checkout" apart from "git failed" would go beyond that decision.
- answered: RLRULES-1: not mine — design must decide where the lock handling lives. The design puts it inline in `_release_prepend_changelog`, and `scripts/release.sh` was already over 500 lines.
- step 1.1: done — scripts/release.sh | if ! flock -w "$_wait" "$_lock_fd"; then
- step 2.1: not needed — docs/adr/ADR-041-flock-serialization-chokepoint.md already holds the amendment from an earlier pass, and this pass changed nothing in it.
