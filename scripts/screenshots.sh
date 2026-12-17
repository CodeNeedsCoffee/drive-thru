#!/usr/bin/env bash
# Regenerates the screenshots in docs/images from the real app screens,
# using a fake Drive (no Google account needed) and a throwaway home folder.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter_root=$(flutter --version --machine | sed -n 's/.*"flutterRoot": *"\([^"]*\)".*/\1/p')
font_dir="$flutter_root/bin/cache/artifacts/material_fonts"
icon_font=$(ls build/*/x64/*/bundle/data/flutter_assets/fonts/MaterialIcons-Regular.otf \
  build/macos/Build/Products/*/*.app/Contents/Frameworks/App.framework/Resources/flutter_assets/fonts/MaterialIcons-Regular.otf \
  2>/dev/null | head -n 1 || true)
if [[ -z $icon_font ]]; then
  echo "Build the app once first (flutter build linux --debug) so the icon font exists." >&2
  exit 1
fi

fake_home=$(mktemp -d)
trap 'rm -rf "$fake_home"' EXIT
HOME="$fake_home" PUB_CACHE="${PUB_CACHE:-$HOME/.pub-cache}" flutter test --update-goldens \
  --dart-define=GDRIVE_CLIENT_ID=example.apps.googleusercontent.com \
  --dart-define=FONT_DIR="$font_dir" --dart-define=ICON_FONT="$icon_font" \
  tool/docs_screenshots_test.dart
echo "Updated docs/images/"
