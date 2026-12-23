## lens-security — fail

- the security lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LYFORM-1 finding, low: The check for a second installer still misses other ordinary ways of writing one, judged by reading its patterns. These slip through: - a download unpacked with `tar zxf` or `| tar zx` (no leading dash, and `x` not first); - a downloaded script run with `| /bin/bash` or `| sudo -E bash`; - a fetch written `git -C "$dir" clone`; - a command linked or copied into `/usr/bin`; - a command placed with `rsync`. The same patterns are the whole of the DSONEI-1 search, and its fixtures try none of these forms. No outside input reaches this; it takes a later change to the repository. — ACCEPTED IF: the check that zBuild has one way to install also fails for a second installing script that downloads, unpacks, runs or places the command in these ordinary ways
