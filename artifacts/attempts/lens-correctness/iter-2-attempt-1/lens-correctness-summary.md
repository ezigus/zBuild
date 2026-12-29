## lens-correctness — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LCCLSD-1 finding, medium: Publishing a release whose issue is already closed adds no release link and prints no warning. The lookup returns closed issues too, and publish then relies on closing with a comment. GitHub's CLI, on an already-closed issue, says it is already closed, posts no comment and reports success (read in cli/cli, pkg/cmd/issue/close/close.go, closeRun). The fake `gh` in tests/lib/release-gh-fake.sh differs: it adds the comment whatever the issue's state, so no test can show this. The publish step is the only place in the change that closes an issue. — ACCEPTED IF: once a release is published, its issue is closed and holds a link to the release, also when the issue had already been closed before publishing
