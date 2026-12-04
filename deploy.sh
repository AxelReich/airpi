#!/usr/bin/env bash
# Run on your Mac/PC: copies this repo (including the git-ignored airpi.env
# and .config/.env with the Soloist API key) to the Pi, then runs the installer.
#
#   ./deploy.sh                 # defaults to axel@airpi.local
#   PI=pi@raspberrypi.local ./deploy.sh
set -euo pipefail

PI="${PI:-axel@airpi.local}"
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -f "$REPO_DIR/.config/.env" ]] && ! grep -q '^SOLOIST_API_KEY=.' "$REPO_DIR/.config/.env"; then
  echo "!! .config/.env has no key after SOLOIST_API_KEY= (the installer will ask for it instead)"
fi

echo "==> Copying repo to $PI:~/airpi"
rsync -az --delete --exclude .git --exclude '*.tar.gz' \
  --chmod=D700,F600 "$REPO_DIR/" "$PI:~/airpi/"
# rsync --chmod above made everything private; restore exec bits on scripts.
ssh "$PI" 'chmod +x ~/airpi/install.sh ~/airpi/deploy.sh ~/airpi/scripts/*.sh'

echo "==> Running installer on the Pi"
ssh -t "$PI" 'cd ~/airpi && ./install.sh'
