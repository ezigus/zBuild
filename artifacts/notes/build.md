# build notes (#2660) — complete
- All plan steps DSSTEP-18..32 implemented. This round added the missing claude --version gate (tool-hook.sh),
  PostToolUse died-check fallback (permissions.sh), ADR-004 §6 old-CLI sentence, warning wording.
- read-fence/read-redact/read-stopped, call-hook, call-tools, router-permissions-deny and the 5 superseded tests pass.
- Records written to scratch/build/build-reply.txt. Nothing left.
