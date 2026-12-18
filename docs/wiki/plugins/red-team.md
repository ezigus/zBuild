# red-team

red-team is a persona that makes a reviewer or stage think like an attacker, looking for the way around each safeguard instead of checking that the safeguard exists. It is for anyone who wants a stage to test whether a protection can be bypassed.

## How to use

The source data gives no usage for this plugin. A persona is not run on its own. You apply it by name (`red-team`) to a stage or review call that should take the attacker's point of view. The task itself comes from that call's prompt, not from the persona.

## Reference

| Field | Value |
|---|---|
| name | red-team |
| kind | persona |
| version | 0.1.0 |
| summary | Thinks like an attacker looking for the way around each safeguard. |
| tier_default | not set |
| hooks | not declared in the source data |
| requires | not declared in the source data |
| inputs | not declared in the source data |
| outputs | not declared in the source data |

## Advanced

_Newcomers can skip this section._

- A persona supplies a role mindset only. The job a stage performs belongs in that stage's prompt.
- The source data has no `tier_default`, so model selection falls to the router and `config/models.json`, never a model name in the plugin.
- Hooks, requirements, inputs and outputs were not supplied. Check the plugin's `manifest.yaml` before relying on any of them.

_See docs/DOC-STYLE.md for the full prose standard._
