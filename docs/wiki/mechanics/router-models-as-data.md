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
- **Tiers:** `T0`–`T4`. `T0` (WASM) is not implemented, so asking for it returns exit code 2. Any value outside `T0`–`T4` is also rejected with 2.
- **Model lookup:** the tier is mapped to a model through `config/models.json`. The router takes `candidates[0]`. The UCB1 bandit that would choose among candidates is deferred (#29).
- **Exit codes:** `0` success, `1` recoverable failure, `2` fatal.
- **Tier resolution:** `resolve_tier` (from `scripts/lib/tier-resolve.sh`) takes the manifest's `config.tier_default`. `ZBUILD_<ID>_TIER` overrides it.
- **Redaction:** the router redacts every prompt itself before the model call, and a refusal returns 2. `--skip-precondition` needs the operator override (`ZBUILD_SCOPE_OVERRIDE=1` plus a token file).
- **Timeout:** the per-stage template `router.timeout_s` takes precedence over `ZBUILD_ROUTER_TIMEOUT`, which takes precedence over the 300s default.
- **Rate limits:** a rate or session limit from the model CLI is reported as such, not as a generic failure.
- **Done word:** a line that matches the done sentinel counts, ignoring case, spacing and punctuation (`LOOP_COMPLETE.` and `**LOOP_COMPLETE**` both match). A call that was told its time is up never has its done word taken.
- **Loading:** a guarded base include that is missing or fails to parse stops the process with a message naming the file. For a parse failure, the message includes the parse error.

## Advanced

_Newcomers can skip this section._

- **ADR-003:** model selection goes through `core/router` reading `config/models.json`. Tier ordinals are stable, while model names change. A manifest can declare its own router budget, read with `manifest_router_knob`.
- **ADR-004:** redaction is applied by construction, so `apply_scope_redaction` is loaded in the model-call path.
- **ADR-054:** a stage's persona is delivered the way the provider takes it, so the model lookup comes before redaction. Persona resolution follows the chain env, map element, template stage, manifest call, then template global. If none names a persona, none is used.
- **ADR-067 §2:** the router checks a stage prompt's order with `stage_prompt_check` before every model call.
- **ADR-065:** `route.sh` is sourced by every routing plugin, so it avoids extra processes when loading. It has no `set -euo pipefail` at file scope because that would change the caller's options.
- **Tools:** each call's tools come from its stage's manifest (ADR-003 §3, `core/router/call-tools.sh`).
- **Permissions:** `core/router/permissions.sh` supplies `acceptEdits` plus a settings file, replacing `--dangerously-skip-permissions` (#1919).

_See docs/DOC-STYLE.md for the full prose standard._
