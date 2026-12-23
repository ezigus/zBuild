## lens-scope — fail

- the scope lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LSGRDN-1 finding, low: The new "only one installer" check in tests/integration/one-install-path-test.sh recognises a second installer only by its file name containing "install", or by the words "installer" or "installs zbuild" in its first 12 lines. A second installer named otherwise, such as a bootstrap or setup script whose header says it sets up zBuild, passes it. So does one that says "installer" only below the 12th line. Both forms are in the same matching loop — ACCEPTED IF: the test notices a second way to install zBuild whatever its script is called or however its header words it
