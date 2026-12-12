#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")" && pwd)
case "${1:-}" in
  '') mode=--prepare-defaults ;;
  --configure) mode=--configure ;;
  -h|--help)
    printf 'Usage: bash install.sh [--configure]\nUse --configure to enter a different router address, login, or plan speed.\n'
    exit 0
    ;;
  *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
  echo 'Only --configure is supported.' >&2
  exit 2
fi

bash "$root/scripts/install-collector.sh" "$mode"
bash "$root/scripts/build-dashboard.sh"
bash "$root/dist/install-dashboard.sh"
