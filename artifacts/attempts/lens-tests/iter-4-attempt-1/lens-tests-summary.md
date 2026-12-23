## lens-tests — pass

- the tests lens found no low or medium or high or critical problem the change introduced that fails it

- LTADRE-1 note, medium: The rewritten Enforced by entry for ADR-008 §2 names only tests of the Bash floor and of the required-software list. None of the tests it names checks the rest of the statement: that Node is needed only to install, that CI runs the current Node LTS, that package.json declares the minimum, that a production dependency is pinned to its minor, or that package-lock.json is committed. The entry it replaced named a test that checked none of §2, so the gap is older than this change, and the design leaves it outside this issue. — ACCEPTED IF: each part of ADR-008 §2 is checked by a test its Enforced by entry names
