# design notes (#1602)
State: design revision complete in scratch/design/design-reply.txt (answers DSCHCK-10/11/12, DSCOVR-2/3/5). Nothing left but to give it as the answer.
Shape: one job prepares, opens PR (App token), auto-merge with workflow token, waits, publishes itself; queue: max; guard against unfinished earlier release; Publish job only for hand merges. Skip only when nothing merged since last tag; release count includes A.B.0.0 (else 1.2.0.0 is recomputed).
Facts: release.sh is on the always-shrink list (792); wiki repo exists; same-job publish never runs today (boolean vs 'true').
