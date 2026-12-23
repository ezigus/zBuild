## lens-sre — fail

- the sre lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LECLN-1 finding, low: The test builds its clone without checking that the copy succeeded. It runs with no exit-on-error, and nothing reads the status of the archive pipeline. The name search and the install comparison both skip any listed file that is missing from the clone, so a partial copy can still pass "nothing names the removed installer" for files that were never searched. The only trace would be a message from the archive tool, not a failed assertion. The same unchecked setup appears in the later copy of the clone made for the ADR lint check and in the linking of programs into the stand-in search path — ACCEPTED IF: a clone or setup that could not be made in full is reported as a failure that says why, never as a passing search
