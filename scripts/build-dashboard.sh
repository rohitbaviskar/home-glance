#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
output=${1:-"$root/dist/install-dashboard.sh"}
mkdir -p "$(dirname "$output")"
temporary=$(mktemp "$(dirname "$output")/.home-glance.XXXXXX")
trap 'rm -f -- "$temporary"' EXIT
cat "$root/scripts/lib/dashboard-prefix.sh" "$root/dashboard/overview.html" \
  "$root/scripts/lib/dashboard-suffix.sh" > "$temporary"
bash -n "$temporary"
chmod 755 "$temporary"
mv -f -- "$temporary" "$output"
printf 'Built %s\n' "$output"
