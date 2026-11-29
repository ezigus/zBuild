## review-lens-red-team — pass

- found: low: The lock covers the whole read-check-write, but a malformed version skips the idempotency guard. A version that is empty or has a non-numeric form such as `1.2.3-rc1` is never checked for an existing section, so the serialized writes can still add duplicate sections for it. (scripts/release.sh)

- score: 9
