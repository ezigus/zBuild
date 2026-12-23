## lens-performance — fail

- the performance lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LPCMP-1 finding, medium: The new test starts one `cmp` process for every file under `scripts/`, `core/`, `plugins/` and `config/`, several hundred in all. It does this on every suite run, locally and in CI, and the number grows with each file added to the runtime. Each directory could be compared in one pass. The same file also starts a subshell for each listed program, through `command -v` inside `_path_without`, but that list is short and fixed, so that cost is small. — ACCEPTED IF: the check that `install.sh` behaves as before still compares every installed file, and the number of programs it starts does not grow with the number of files
