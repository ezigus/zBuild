# design notes #2535
Answer written (complete) to scratch/design/design-reply.txt: adds DSBODY, DSBODF, DSMENT, DSMENF, DSCLSG, DSADR5 + 2 decisions + 6 steps (fixes LRSQAT-1, LUCLAM-1), 22 requirement holds.
Facts: release workflow mark = ZBUILD_RELEASE_LOCK_HELD=1. Fake gh (tests/lib/release-gh-fake.sh) is the test's; may need `issue edit`.
No existing assertion becomes wrong. Questions DSASKQ-1..3 still hold.
Left: nothing.
