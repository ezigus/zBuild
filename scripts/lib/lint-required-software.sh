#!/usr/bin/env bash
# scripts/lib/lint-required-software.sh [root] — no code asks whether a program
# of config/required-software.txt is installed (ADR-023 §3). zbuild checks the
# list at start, so a branch that carries on without one is a race or an unbounded
# wait that reads as a working run. The list's own checker is the one exception;
# a line that must ask anyway says why: `# required-software-ok: <reason>`.
set -euo pipefail

root="${1:-$(cd "${BASH_SOURCE[0]%/*}/../.." && pwd)}"
list="$root/config/required-software.txt"
[[ -f "$list" ]] || { printf 'lint-required-software: %s not found\n' "$list" >&2; exit 1; }

names=""
while IFS=$'\t' read -r p _; do
    [[ -z "$p" || "$p" == \#* ]] && continue
    # A name goes into a regex below: only one that matches itself exactly is taken.
    [[ "$p" =~ ^[A-Za-z0-9_|-]+$ ]] || { printf 'lint-required-software: cannot match list name %s\n' "$p" >&2; exit 1; }
    names+="${names:+|}$p"
done < "$list"

dirs=()
for d in core scripts plugins; do [[ -d "$root/$d" ]] && dirs+=("$root/$d"); done
(( ${#dirs[@]} )) || { printf 'lint-required-software: nothing to check\n'; exit 0; }

hits="$(grep -rnE --include='*.sh' "command -v ($names)([^A-Za-z0-9_-]|\$)|zbuild_has_flock" "${dirs[@]}" 2>/dev/null || true)"
bad=""
while IFS= read -r h; do
    [[ -z "$h" ]] && continue
    case "$h" in
        "$root"/scripts/lib/required-software.sh:*|"$root"/scripts/lib/lint-required-software.sh:*) continue ;;
        "$root"/plugins/*/tests/*) continue ;;
        *"# required-software-ok:"*) continue ;;
    esac
    bad+="  ${h#"$root"/}"$'\n'
done <<< "$hits"

if [[ -n "$bad" ]]; then
    printf 'lint-required-software: code asks whether a required program is installed (ADR-023 §3);\n' >&2
    printf 'zbuild checks config/required-software.txt at start, so use the program:\n%s' "$bad" >&2
    exit 1
fi
printf 'lint-required-software: no code asks whether a required program is installed\n'
