## lens-correctness — fail

- the correctness lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LCSCAN-1 finding, low: The new "only one installer" guard recognises an installer only when its file name contains "install", or its first 12 lines contain "installer" or "installs zbuild". Several second installers would pass it: `scripts/bootstrap.sh` or `scripts/get-zbuild.sh` headed "# Install zBuild from GitHub" or "# zBuild remote setup: curl … | bash"; one headed "Installs the zBuild engine"; and one whose header text comes after line 12. This is the only guard of this kind in the change. — ACCEPTED IF: a second shell script that installs zBuild is caught however it is named or described, or what the guard is meant to recognise is stated and matches "zBuild has one way to install".
