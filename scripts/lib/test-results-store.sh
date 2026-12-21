#!/usr/bin/env bash
# scripts/lib/test-results-store.sh — where zBuild's runner leaves each test file's
# result lines and exit code for scripts/test-results.sh (ADR-078 §3).
# Sourced library: inherits caller's pipefail settings; do not add set -euo pipefail here.

# zb_test_results_store_v <var> — the folder in the tree the run is in ($PWD):
# it goes when that tree goes, and a checkout holds one (git ignores it).
zb_test_results_store_v() { printf -v "$1" '%s' "$PWD/.zbuild/test-results"; }
