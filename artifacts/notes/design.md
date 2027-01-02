# design notes (#2660)
- Reply complete in scratch/design/design-reply.txt: fixes DSCHCK-51 (hook checks `claude --version` >= 2.1.319 before relying on a masked replacement; new SPEC DSOLDC) and DSCOVR-11 (new SPEC DSNGRP, Grep of own notes file). Give that file as the answer.
- Branch holds an earlier implementation; the DSDIED `||` fallback and the version check are not in it.
- Current full text of DSDECI-13 before this change is in artifacts/design-output.json.
