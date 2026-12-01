#!/usr/bin/env bash
# scripts/lib/test-order-cache-prune.sh <ref> — delete the older test-order
# caches on <ref>, keeping the newest of each OS and job (#2684, ADR-065 §5).
#
# CI saves the order cache under a new key every run (an Actions cache key cannot
# be overwritten), so entries pile up. Run only by the separate prune job, which
# checks out the default branch: the jobs that run a change's code never hold a
# token that may write Actions. Housekeeping only: a token that may not list or
# delete is a warning on the run, never a failed job (zb_test_order_prune).
set -euo pipefail

_TOCP_HERE="$(cd "${BASH_SOURCE[0]%/*}" 2>/dev/null || true; pwd)"
# shellcheck source=./test-order-cache.sh
source "$_TOCP_HERE/test-order-cache.sh"

zb_test_order_prune "${1:?usage: test-order-cache-prune.sh <ref>}"
