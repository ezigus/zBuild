## lens-rules — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LURELK-1 finding, medium: ADR-048's Release issue statement says the issue is "looked for again and opened under a lock of its own", but no test named in Enforced by shows the second lookup. DSRACE-1 and DSRACR-1 only try a second run while the lock is still held. DSRRRN-1 and DSLAGR-1 find the issue on the first lookup. Removing the second `release_issue_find` in `release_issue_ensure` would leave every named test passing, and two runs could then open two issues. The rule broken is "Every ADR statement has a test, named in the ADR's Enforced by section". No other statement added by this change was found with the same gap — ACCEPTED IF: a test named in ADR-048's Enforced by section shows that a run which found no issue, while another run then opened it and gave the lock back, opens no second one
