## lens-security — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LYAUTH-1 finding, high: On this public repository, any GitHub user can open an issue titled with the next release's name, which is predictable. The lookup made before any Release PR exists takes the newest open issue with that exact title and never checks who opened it, so the outsider's issue becomes the release's issue. The release then writes its number into the Release PR, opens no issue of its own (so the maintainer is never @mentioned), reports failures on a thread the outsider wrote, and closes it at publish. The same lookup serves both the preparing step and the failure report, since both open the issue through one function — ACCEPTED IF: an open issue that the release itself did not open is never taken as the release's issue, and the release still opens its own and mentions the maintainer
