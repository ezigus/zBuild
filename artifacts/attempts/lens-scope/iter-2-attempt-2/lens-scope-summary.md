## lens-scope — fail

- the scope lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LSSCAN-1 finding, low: The new "only one installer" check in tests/integration/one-install-path-test.sh still lets a second installer through when it is written in other ordinary ways. One is a command directory built from a prefix (a PREFIX set to the user's .local folder, then a link into "$PREFIX/bin"). Another is a link command continued onto a second line, with the directory on that line. A third is changing into the command directory first and then linking. The same applies to a placing line that holds a "#" inside an expansion before the directory, since the line patterns stop at any "#". All of these are in the same directory and placing patterns — ACCEPTED IF: the test notices a second script that installs zBuild into a user's command directory however that script writes the directory or lays out the command
