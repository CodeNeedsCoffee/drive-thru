#!/usr/bin/env bash
# Runs flutter with your Google OAuth client built in, taken from .env.
#
#   scripts/flutter.sh run -d linux
#   scripts/flutter.sh build macos --release
#
# Each value can be plain text or a 1Password secret reference
# (op://vault/item/field), which is read with the 1Password CLI. Variables
# already set in the environment win over .env, so `op run` works too.
# With no client at all, the app builds with its in-app setup screen.
set -euo pipefail
cd "$(dirname "$0")/.."

keys="GDRIVE_CLIENT_ID GDRIVE_CLIENT_SECRET"

# Prints KEY's value from .env (last one wins), without quotes.
from_env_file() {
  [[ -f .env ]] || return 0
  sed -n "s/^[[:space:]]*\(export[[:space:]][[:space:]]*\)\{0,1\}$1[[:space:]]*=[[:space:]]*//p" .env |
    tail -n 1 |
    sed -e 's/[[:space:]]*$//' -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

tmp=$(mktemp "${TMPDIR:-/tmp}/drive-thru-env.XXXXXX")
trap 'rm -f "$tmp"' EXIT
chmod 600 "$tmp"

found=0
missing=""
for key in $keys; do
  value="${!key:-}"
  [[ -n $value ]] || value=$(from_env_file "$key")
  if [[ $value == op://* ]]; then
    if ! command -v op >/dev/null 2>&1; then
      echo "$key is a 1Password reference, but the 1Password CLI (op) is not installed." >&2
      echo "Install it: https://developer.1password.com/docs/cli/get-started/" >&2
      exit 1
    fi
    value=$(op read "$value") || { echo "1Password could not read $key." >&2; exit 1; }
  fi
  if [[ $key == GDRIVE_CLIENT_ID && -n $value && $value != *.apps.googleusercontent.com ]]; then
    echo "GDRIVE_CLIENT_ID doesn't look like a Google client ID: it should end in" >&2
    echo ".apps.googleusercontent.com. Copy the whole Client ID from Google Cloud." >&2
    exit 1
  fi
  if [[ -n $value ]]; then
    found=$((found + 1))
    printf '%s=%s\n' "$key" "$value" >> "$tmp"
  else
    missing="$missing $key"
  fi
done

if [[ $found -eq 0 ]]; then
  echo "No Google client in .env: the app will show its setup screen instead." >&2
  flutter "$@"
elif [[ -n $missing ]]; then
  echo "Missing in .env:$missing" >&2
  exit 1
else
  flutter "$@" --dart-define-from-file="$tmp"
fi
