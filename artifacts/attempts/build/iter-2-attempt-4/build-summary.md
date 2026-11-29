## build — unusable

- changed docs/adr/ADR-041-flock-serialization-chokepoint.md, scripts/release.sh (+6 / -6)

- over 1 pass(es), 1 iteration(s)
- answered: RLCORRECTNESS-2: done — scripts/release.sh | removed `[[ "$_wait" =~ ^[0-9]+$ ]] || _wait=30`; the value goes straight to `flock -w`, and a bad one now fails closed.
- answered: RLSCOPE-2: done — scripts/release.sh | removed the silent-replacement validation line.
- answered: RLSRE-3: done — scripts/release.sh | removed the silent replacement; a malformed value makes `flock` fail and the release exits 1 with "could not take CHANGELOG lock".
- answered: RLPERFORMANCE-2: wrong — the `git rev-parse` call is needed to find the lock path before the idempotency check, which has to run inside the lock. It is once per call, and the design fixes the order.
- answered: RLRULES-4: wrong — the design placed the lock handling inline in `scripts/release.sh`, and the issue's scope names no other code file. The file was already over 500 lines, and splitting it is unrelated work.
- step 1.1: done — scripts/release.sh | error "release: cannot take CHANGELOG lock zbuild-changelog.lock, git failed: $_gerr"
- refused: step 2.1's quote is not in any line of docs/adr/ADR-041-flock-serialization-chokepoint.md: the lock (error naming — quote the line you added that does the step, or answer not needed and why (the step: Add an amendment to ADR-041 recording the fail-closed exception, wait variable and lock path, and naming its enforcing tests inline)
