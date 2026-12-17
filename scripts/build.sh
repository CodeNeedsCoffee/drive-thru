#!/usr/bin/env bash
# Builds a release of Drive-Thru for this computer (Linux or macOS) with your
# Google client from .env built in (see scripts/flutter.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

case "$(uname -s)" in
  Linux)  target=linux ;;
  Darwin) target=macos ;;
  *) echo "Unsupported system: $(uname -s)" >&2; exit 1 ;;
esac

scripts/flutter.sh build "$target" --release

if [[ $target == linux ]]; then
  echo "Built: build/linux/x64/release/bundle/drive_thru"
else
  echo "Built: build/macos/Build/Products/Release/Drive-Thru.app"
fi
