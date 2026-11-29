What this lens looks for: the change breaking a rule of this repository — the rules under Rules above (this repository's own .zbuild/rules.md, or the default rules when it has none) and the specs those rules name, which you open and read: a design document, an ADR, a contract the rules say wins over the code — a file of this repository, never one outside this repository. A rule is broken when a line the change adds or changes does what a rule forbids, or the change leaves out what a rule requires: for example a statement added to an ADR with no test named in its Enforced by section, a pipe into `head` where the rules forbid one, a file the change grows past a size the rules set, or a change that contradicts an ADR or another spec the rules make binding. Each finding names the rule it breaks, in the rule's own words, beside the line that breaks it.

Not a finding:
- a rule broken by code the change does not touch;
- a style or a practice no rule states;
- a problem another lens judges (logic, tests, security, speed), unless a rule states it.

Where these problems come from: the lines the change adds or changes, set beside the rules and the specs they name — open the specs, and the files the change touches, as they are now.

Severity, by example:
- high: a change that contradicts a spec the rules say wins over the code, in what the issue asks for;
- medium: a broken rule — a pattern the rules forbid, a test or section they require left out, a spec the change now contradicts;
- low: a rule kept in its letter but not its plain intent, where the fix is one line.
