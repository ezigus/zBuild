#!/usr/bin/env bash
# Tests: `zbuild version` reads the install record of the engine that runs
# (issue #595, #2828, ADR-023).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck source=../../scripts/lib/helpers.sh
source "$REPO_ROOT/scripts/lib/helpers.sh"
# shellcheck source=../../tests/lib/test-helpers.sh
source "$REPO_ROOT/tests/lib/test-helpers.sh"

print_test_header "zbuild version subcommand reads ZBUILD_HOME/version (#595)"

setup_test_env "zbuild-version-subcommand"

# Simulate an installed tree: copy scripts/ + core/ + plugins/ + config/ into
# a fake ZBUILD_HOME and hand-write a version file.
export ZBUILD_HOME="$TEST_TEMP_DIR/zhome"
mkdir -p "$ZBUILD_HOME"
for d in scripts core plugins config; do
    cp -R "$REPO_ROOT/$d" "$ZBUILD_HOME/$d"
done

FAKE_SHA="deadbeefcafe1234567890abcdef1234567890ab"
FAKE_BRANCH="fixture-branch"
FAKE_DATE="2026-05-31T12:34:56Z"
cat > "$ZBUILD_HOME/version" <<VEOF
sha=$FAKE_SHA
branch=$FAKE_BRANCH
installed_at=$FAKE_DATE
VEOF

# ─── Test 1: version prints SHA + branch + date from version file ────────────
out="$(bash "$ZBUILD_HOME/scripts/zbuild" version 2>&1)" \
    || { echo "$out"; assert_fail "zbuild version exits 0"; exit 1; }
assert_pass "zbuild version exits 0"
assert_contains "version output contains SHA" "$out" "$FAKE_SHA"
assert_contains "version output contains branch" "$out" "$FAKE_BRANCH"
assert_contains "version output contains install date" "$out" "$FAKE_DATE"

# ─── Test 2: missing version file → graceful fallback notice ─────────────────
rm "$ZBUILD_HOME/version"
out2="$(bash "$ZBUILD_HOME/scripts/zbuild" version 2>&1 || true)"
assert_contains "missing version file → notice about re-running install" \
    "$out2" "install"

# ─── Test 3: a 4-part VERSION (ADR-048) surfaces via config/VERSION (#873) ────
# install.sh copies the repo VERSION to $ZBUILD_HOME/config/VERSION; simulate a
# 4-part A.B.C.D value and assert `zbuild version` prints it verbatim.
printf '1.0.3.42\n' > "$ZBUILD_HOME/config/VERSION"
out3="$(bash "$ZBUILD_HOME/scripts/zbuild" version 2>&1 || true)"
assert_contains "4-part VERSION surfaces in version output" "$out3" "zbuild 1.0.3.42"

# ─── Test 4: case-insensitive-FS metadata collision does NOT leak as semver ──
# Re-create the lowercase `version` metadata file (sha=...). On a case-insensitive
# FS $ZBUILD_HOME/VERSION and $ZBUILD_HOME/version are the same inode; the shape
# guard + config/VERSION-first probe must still print the real semver, never sha=.
cat > "$ZBUILD_HOME/version" <<VEOF2
sha=$FAKE_SHA
branch=$FAKE_BRANCH
installed_at=$FAKE_DATE
VEOF2
out4="$(bash "$ZBUILD_HOME/scripts/zbuild" version 2>&1 || true)"
assert_contains "semver line still 4-part (not sha=)" "$out4" "zbuild 1.0.3.42"

# ─── #2828: the record of the engine that runs, whatever ZBUILD_HOME holds ───
# ZBUILD_HOME naming another install, or unset (so a default path), must not
# change which engine `zbuild version` describes (ADR-023 §1).
OTHER="$TEST_TEMP_DIR/other-install"; mkdir -p "$OTHER"
_absent() { if grep -qF -- "$3" <<< "$2"; then assert_fail "$1"; else assert_pass "$1"; fi; }
printf 'sha=0ther0000000000000000000000000000000000\nbranch=other\ninstalled_at=2020-01-01T00:00:00Z\n' > "$OTHER/version"
_eng="$ZBUILD_HOME"
out5="$(ZBUILD_HOME="$OTHER" bash "$_eng/scripts/zbuild" version 2>&1 || true)"
assert_contains "[VR1] an installed engine reports its own record when ZBUILD_HOME names another install" "$out5" "$FAKE_SHA" || true
_absent "[VR1] ...and not the other install's" "$out5" "0ther0000" || true
out6="$(env -u ZBUILD_HOME HOME="$TEST_TEMP_DIR/no-home" bash "$_eng/scripts/zbuild" version 2>&1 || true)"
assert_contains "[VR1] ...and when ZBUILD_HOME is unset" "$out6" "$FAKE_SHA" || true
_ck_sha="$(git -C "$REPO_ROOT" rev-parse HEAD)"
out7="$(ZBUILD_HOME="$OTHER" bash "$REPO_ROOT/scripts/zbuild" version 2>&1 || true)"
assert_contains "[VR2] a checkout reports its own commit when ZBUILD_HOME names an install" "$out7" "$_ck_sha" || true
_absent "[VR2] ...and not the install's record" "$out7" "0ther0000" || true
assert_contains "[VR2] ...and says it is not installed by install.sh" "$out7" "not installed by install.sh" || true
# The record as install.sh itself writes it, not a hand-made copy of its form.
REAL="$TEST_TEMP_DIR/real-install"
HOME="$TEST_TEMP_DIR/real-home" ZBUILD_HOME="$REAL" ZBUILD_INSTALL_DIR="$TEST_TEMP_DIR/real-bin" bash "$REPO_ROOT/install.sh" >/dev/null 2>&1 || true
_real_sha=""; [[ -f "$REAL/version" ]] && _real_sha="$(grep '^sha=' "$REAL/version")"
out8="$(ZBUILD_HOME="$OTHER" bash "$REAL/scripts/zbuild" version 2>&1 || true)"
assert_contains "[VR1] an engine install.sh installed reports the record install.sh wrote" "$out8" "sha: ${_real_sha#sha=}" || true

cleanup_test_env
print_test_results
exit $((FAIL > 0))
