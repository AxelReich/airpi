#!/usr/bin/env bash
# Soloist builds expire 90 days after they are built (the service exits with
# code 10). Run this to fetch the current build and restart the service.
set -euo pipefail

# Only the arm64 URL is verified against Spotify's docs. For ARMv7/x86_64,
# take the URL from https://developer.spotify.com/documentation/soloist
# (Downloads and updates) and pass it as SOLOIST_URL.
if [[ -z "${SOLOIST_URL:-}" ]]; then
  if [[ "$(uname -m)" != "aarch64" ]]; then
    echo "Not aarch64: set SOLOIST_URL to the build for $(uname -m) (see Spotify's Soloist docs)." >&2
    exit 1
  fi
  SOLOIST_URL="https://soloist-builds.spotifycdn.com/soloist_release_arm64.tar.gz"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

curl --fail --location -o "$tmp/soloist.tar.gz" "$SOLOIST_URL"
tar -xzf "$tmp/soloist.tar.gz" -C "$tmp"
test -x "$tmp/soloist"
sudo install -m 755 "$tmp/soloist" /usr/local/bin/soloist
/usr/local/bin/soloist --version

if systemctl --user is-enabled --quiet soloist 2>/dev/null; then
  systemctl --user restart soloist
  echo "soloist restarted"
fi
