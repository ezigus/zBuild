# router-models-as-data

The router turns an abstract quality tier (T0–T4) into a concrete model by reading a config file, so no model name ever appears in zBuild's code. It is for anyone who needs to change which model a stage uses without touching code.

## How to use

Call the router from a plugin that sources `core/router/route.sh`:

```bash
source core/router/route.sh
route_to_model T2 "$prompt"
```

To pick a plugin's tier, declare `config.tier_default` in its manifest. An operator can override it per plugin with `ZBUILD_<ID>_TIER`. To change which model a tier uses, edit `config/models.json`. Never name a model in code.

## Reference

- **defined_in:** `core/router/route.sh`
- **Entry point:** `route_to_model <tier> <prompt> [--skip-precondition] [--model <id>]`.
- **Tiers:** `T0`–`T4`. `T0` (WASM) is not implemented. Asking for it, or for any value outside `T0`–`T4`, returns exit code 2.
- **Model lookup:** the tier is mapped to a model through `config/models.json`. The router takes `candidates[0]`; the UCB1 bandit that would choose among candidates is deferred (#29).
- **Exit codes:** `0` success, `1` recoverable failure, `2` fatal.
- **Tier resolution:** `resolve_tier` (from `scripts/lib/tier-resolve.sh`) takes the manifest's `config.tier_default`; `ZBUILD_<ID>_TIER` overrides it.
- **Timeout:** the stage template's `router.timeout_s` takes precedence over `ZBUILD_ROUTER_TIMEOUT`, which takes precedence over the 300-second default. The value must be a positive integer.
- **Redaction:** the router redacts every prompt itself, before every model call. `--skip-precondition` needs the operator override (`ZBUILD_SCOPE_OVERRIDE=1` plus a token file).
- **Rate limits:** a rate or session limit from the model CLI is reported as such, not as a generic failure.
- **Done word:** a line that matches the done sentinel counts, ignoring case, spacing and punctuation (`LOOP_COMPLETE.` and `**LOOP_COMPLETE**` both do). A call that was told its time is up never has its done word taken.
- **Loading:** a guarded include that is missing or fails to parse stops the process with a message naming the file and, for a parse failure, the error.

## Advanced

_Newcomers can skip this section._

- **ADR-003:** model selection goes through `core/router` reading `config/models.json`. Tier ordinals are stable; model names change. A manifest can declare its own router budget, read with `manifest_router_knob`.
- **ADR-003 §3:** each call's tools are those listed in its stage's manifest (`core/router/call-tools.sh`).
- **ADR-004 §1:** redaction is applied by construction, so `apply_scope_redaction` is always loaded in the model-call path. A refusal to redact returns exit code 2.
- **ADR-027:** the time and turn limits of a call come from the dispatch's one record of both (`zb_call_limits_v`).
- **ADR-054:** a stage's persona is delivered the way the provider takes it, so the model lookup comes before redaction. Persona resolution follows the chain env, map element, template stage, manifest call, template global. If none names a persona, the call has none.
- **ADR-067 §2:** the router checks a stage prompt's order with `stage_prompt_check` before every model call.
- **ADR-065:** `route.sh` is sourced by every routing plugin, so it avoids extra processes when loading. It has no `set -euo pipefail` at file scope because that would change the caller's options.
- **Permissions:** `core/router/permissions.sh` supplies `acceptEdits` plus a settings file, replacing `--dangerously-skip-permissions` (#1919). If the file is absent, the spawn sites fail closed.

_See docs/DOC-STYLE.md for the full prose standard._
