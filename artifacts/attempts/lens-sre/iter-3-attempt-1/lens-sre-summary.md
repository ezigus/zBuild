## lens-sre — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- LEMSG-1 finding, low: At publish, a failed lookup of the release's issue and a lookup that finds none print the same warning, "no release issue to close". After a failed lookup the issue may well exist and stay open, and only the error line before the warning says otherwise — ACCEPTED IF: the run's warning does not say there is no issue to close when the issue could not be looked up
