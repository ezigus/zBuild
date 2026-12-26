What this lens looks for: logic the change gets wrong — an off-by-one, an empty or missing value it does not handle, a wrong assumption about the shape of data, a branch that never runs or always runs, and a fix that closes the case it was made for but leaves the outcome open; the finding names an input of the same kind, within the issue's scope, it still gets wrong. You judge what the code does when it runs, rather than what its tests prove.

Not a finding:
- a case no caller reaches: name the caller that reaches it, or it is not one;
- another way of writing code that already gives the right result.

Where these problems come from: the values the code's callers really pass and the data it really reads — open them.

Severity, by example:
- critical: the main path returns the wrong result or loses data;
- high: a case the issue names is handled wrongly;
- medium: an edge case a caller really passes that the change gets wrong;
- low: a misleading message or name.
