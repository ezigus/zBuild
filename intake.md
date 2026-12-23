[ADR-023 §1] Retire scripts/install-remote.sh: one install path

**Outcome**
zBuild has one way to install: `install.sh`. The second installer, `scripts/install-remote.sh` (a `curl … | bash` script that symlinks `~/.local/bin/zbuild`), is gone, along with the test that covers only it.

**Done when**

- `scripts/install-remote.sh` and its test are gone.

- Nothing outside the legacy tree and the dated audits names `install-remote`.

- Docs and ADRs no longer describe a second installer, and any rule a removed test enforced is still enforced by a test that remains.

- `install.sh` behaves as before: its tests pass unchanged.
