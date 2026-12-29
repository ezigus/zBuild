## lens-security — fail

- found a low or medium or high or critical problem the change introduced, or raised a suspicion

- suspected, not confirmed: A title listed on the release's issue is made mention-safe only for a typed @. The body builder in `release_issue_open` puts a zero-width space after each literal @ and passes HTML character references through, so a title holding `&#64;name`, `&#x40;name` or `&commat;name` renders as @name, and GitHub may read it as a mention and notify that person. The numbers-only fallback carries no titles, and the failure comment and the publish comment carry none either, so the issue body is the one place in this change. The DSPING-1 case tries only the typed form (scripts/lib/release-issue.sh: "[[ -n "$n" ]] && body+="- #${n} ${t//@/@$zwsp}"$'\n' nums+="- #${n}"$'\n'") — what would confirm it: create an issue on a scratch repository whose body holds `- #1 &#64;<a second account>` and see whether that account is linked and notified
