## review_lenses

all 8 stages finished

- lens-security: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
- lens-performance: pass — found no low or medium or high or critical problem the change introduced that fails it
- lens-red-team: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
- lens-correctness: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
- lens-tests: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
- lens-scope: fail — found that the issue itself is wrong: Each published release now closes its own issue, and the version's D counts every closed issue through `_versioning_issues_since` in scripts/lib/versioning/initiative-count.sh. So each earlier release issue raises the next version number by one. The change leaves release issues out of the empty-week skip, the release notes, the coverage check and the new issue's list, but not out of D. The issue asked for no change to version numbering. — ACCEPTED IF: giving each release its own issue does not change the version a release computes, or the issue's text says release issues count toward it
- lens-sre: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
- lens-rules: fail — found a low or medium or high or critical problem the change introduced, or raised a suspicion
