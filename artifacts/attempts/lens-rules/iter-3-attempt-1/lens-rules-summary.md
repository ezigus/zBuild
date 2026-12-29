## lens-rules — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LULIM-1 finding, low: ADR-048 §1 says `D` counts the closed issues "with no limit", but to leave release issues out the version now lists every closed issue assigned to the maintainer since the initiative release, work issues included, through a list that fails at 1000. If that many are assigned and closed in one initiative, no version can be computed. `release_notes_own_closed_count` is the only new capped list in the version count; the 1000 limit on the release-issue lookup is stated in §3. No issue is assigned to the owner on GitHub today, so this is unlikely — ACCEPTED IF: the closed-issue count that gives `D` still has no limit, or ADR-048 says where it now has one
