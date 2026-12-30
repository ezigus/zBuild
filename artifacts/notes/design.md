# Design notes (#2535)
- Reply written and complete: scratch/design/design-reply.txt (delta on the recorded plan). Fixes DSCHCK-7..10; requirement holds included.
- Design now: release issue identified by title + author (github-actions[bot] or OWNER/MEMBER/COLLABORATOR); no issue lock (report job joins concurrency group zbuild-release); report finds the issue by the run link in its body, else VERSION / computed version; lock-library step and lock SPECs removed; new SPECs DSREAS DSDRFT DSWAIT.
- base-code has no release issue; the worktree branch holds an earlier implementation that differs. No superseded base assertion found.
- Left: nothing.
