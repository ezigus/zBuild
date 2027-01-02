# design notes (#2535)
DONE: reply at scratch/design/design-reply.txt fixes DSCHCK-13, 14, 15 and DSCOVR-1 (changed records only; return it as the answer).
Key choices: own issue = bot author + marker(run id, version), title not used; publish report version = merged commit's
VERSION file; release_lock_take returns 3 only for "Reference already exists"; lock failure before a version exists is unreported.
Worktree holds an earlier build that differs from the plan; base code is runs/.../base-code. release.yml must stay <500 lines.
