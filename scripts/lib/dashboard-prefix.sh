#!/usr/bin/env bash
# Installs the browser overview on the existing Airtel dashboard.
set -Eeuo pipefail
umask 077

app="$HOME/airtel-dashboard"
url='http://127.0.0.1:8787'
for tool in node curl; do
  if ! command -v "$tool" >/dev/null; then
    printf 'This update needs %s from the existing Airtel setup. Run it inside Termux.\n' "$tool" >&2
    exit 1
  fi
done
if [ ! -f "$app/dashboard.js" ] || [ ! -f "$app/router-config.json" ] || [ ! -f "$app/start.sh" ]; then
  echo 'The existing Airtel dashboard was not found in Termux.' >&2
  exit 1
fi
app=$(cd "$app" && pwd -P)
stage=$(mktemp -d "$app/.overview-update.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT

cat > "$stage/overview.html" <<'OVERVIEW_HTML'
