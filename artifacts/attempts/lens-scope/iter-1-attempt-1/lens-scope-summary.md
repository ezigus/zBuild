## lens-scope — pass

- found no low or medium or high or critical problem the change introduced that fails it

- LSDRY-1 question: "any run of the release workflow" could include a dry run, which computes a version but releases nothing. The change gives a dry run no issue and does not report its failures, and ADR-048 says so ("never one of a dry run"); ASSUMED: a dry run is not a release — ACCEPTED IF: the issue says whether a dry run of the release workflow gets an issue and has its failures reported
