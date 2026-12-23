## lens-rules — pass

- the rules lens found no low or medium or high or critical problem the change introduced that fails it

- LUDEP-1 note, low: ADR-008 §2's repointed Enforced by entry covers only the bash floor, and at a different floor from the one the statement gives. §2 says "bash (5 or later)", while the named tests require 5.3 and reject 5.2. No test is named for the rest of §2: Node needed only to install, CI on the current Node LTS, the minimum declared in the package file, production dependencies avoided or pinned to a minor, and the lock file committed. The rules say "Every ADR statement has a test" and "ADRs must not contradict each other". The removed test checked none of this, so the gap and the floor mismatch were there before this change. — ACCEPTED IF: the dependencies decision states the same bash floor as the install decision, and each part of its runtimes statement has a named test
