# build notes (#2660) — hand-off
State: all 13 plan steps are implemented. route.sh is 1354 lines; lint-function-size, lint-file-size pass; read-fence (125) and read-redact (61) pass.
Left: nothing in code; only the records in scratch/build/build-reply.txt.
Outside scope: the token-folder rule checks the unresolved path, so a ~ path to the token file inside the stage scratch passes it, as before this change.
