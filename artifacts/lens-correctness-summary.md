## lens-correctness — fail

- the correctness lens found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LCREL-1 finding, medium: The next release will write the removed script's name back into `CHANGELOG.md`, and the new repository-wide search will then fail. `release_notes_generate` copies closed issue titles and merged PR titles word for word into the changelog, and this issue's title, "[ADR-023 §1] Retire scripts/install-remote.sh: one install path", holds the name. A PR title that repeats it does the same. `CHANGELOG.md` is not among the places the search leaves out. The only guard is that a person remembers to reword both titles first, and nothing in the change does or checks that before the release is cut. — ACCEPTED IF: cutting the next release as usual leaves "Nothing outside the legacy tree and the dated audits names `install-remote`" true and the test suite passing, without anyone having to remember to reword a title.
