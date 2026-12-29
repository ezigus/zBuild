# build notes (#2660) — hand-off
State: all 13 plan steps are implemented to the current design (old copy = a place for every read-files call of a run that has one; no ZBUILD_ROUTE_READ_BASE; design's run.sh unchanged from base).
read-fence (356) and read-redact (63) pass, as do call-tools, call-hook, judge-tools, read-github-tool, router-permissions-deny. Records are written in scratch/build/build-reply.txt.
Left: nothing.
Outside scope: the token-folder rule checks the unresolved path, so a ~ path to the token file inside the stage scratch passes it, as before this change.
