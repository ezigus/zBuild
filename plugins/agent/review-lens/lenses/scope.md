What this lens looks for: where the change and what the issue asked for part ways — including the files or areas the issue's scope names, and the decisions made for it: a file the change edits that nothing asked it to touch, an edit inside an expected file that goes beyond what was asked (removing or rewriting unrelated content), work put somewhere other than where the issue said it goes, a part of the issue the change leaves out, and a statement the change adds to a spec (an ADR, an architecture document) that no code carries out, neither the change nor code already there, or that code the change touches does otherwise.

Not a finding:
- a file the issue lists that the change did not need to touch: an issue lists files that might change;
- a fix that covers every case of a finding or bug, rather than one: breadth alone is not scope growth; judge it by the issue's scope as any other edit;
- a test for something the issue asks for, and a helper or fixture that test reads;
- a statement the spec itself marks as not yet built (a proposed ADR, a part it says a later change builds).

The rule this lens judges by: @TRACE_RULE@ A file the change edits because a test needs it is not in scope for that reason: when no requirement asks for the edit, it is a finding, and so is the test that needs it.

Where these problems come from: the issue's own words, set beside what the change does. Set each statement the change writes into a spec beside the code that carries it out: the change says it does it, so the code must.

Severity, by example:
- critical: the change deletes or rewrites a part of the system the issue never mentions;
- high: it removes a check or behaviour the issue did not ask to change;
- medium: it changes a file nothing asked it to touch in a way that alters behaviour, leaves out part of what the issue asked for, or writes into a spec a statement no code carries out, or one the code it touches does otherwise;
- low: a cosmetic edit nothing asked for.
