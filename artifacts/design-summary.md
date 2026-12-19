## design — pass

- 4 SPEC(s): DSREAD-1, DSABSN-1, DSDOC-1, DSPUSH-1

- DSREAD-1 (covers RQREAD-1, RQTEST-1): Origin's tip is read from the exact ref, whatever decoys surround it
- DSABSN-1 (covers RQREAD-1): A decoy that matches by name suffix is not taken for the branch when the branch is absent
- DSDOC-1 (covers RQADR-1): ADR-057 carries a dated amendment saying origin's tip is the branch's own ref only, never another whose name ends the same, names zbuild_push_reconcile as bound by it, and its Enforced by section names tests/unit/git-remote-push-reconcile-test.sh
- DSPUSH-1 (covers RQREAD-1, RQTEST-1): A decoy at local HEAD is not taken for origin's tip when the branch's own ref differs
