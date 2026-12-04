#!/usr/bin/env bash
# airpi installer: turns a Raspberry Pi (Raspberry Pi OS Lite, 64-bit) into
#   - an AirPlay receiver  (shairport-sync + nqptp, built from source)
#   - a Spotify Connect device (Spotify Soloist, official)
# that both play to a Bluetooth speaker via PipeWire.
#
# Run as your normal user (not root) from the repo folder:
#   cp airpi.env.example airpi.env && nano airpi.env
#   ./install.sh
# Safe to re-run: it skips builds that are already present
# (FORCE_BUILD=1 ./install.sh to rebuild).
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="${SRC_DIR:-$HOME/src}"

log()  { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33m!! %s\033[0m\n' "$*"; }
die()  { printf '\033[31mxx %s\033[0m\n' "$*" >&2; exit 1; }

[[ $EUID -ne 0 ]] || die "Run as your normal user, not root (services run per-user). It uses sudo where needed."
command -v sudo >/dev/null || die "sudo is required"

if [[ -f "$REPO_DIR/airpi.env" ]]; then
  # shellcheck disable=SC1091
  source "$REPO_DIR/airpi.env"
else
  warn "No airpi.env found, using defaults (copy airpi.env.example to customize)."
fi
AIRPLAY_NAME="${AIRPLAY_NAME:-Bose}"
SPOTIFY_NAME="${SPOTIFY_NAME:-$AIRPLAY_NAME Spotify}"
SPEAKER_MAC="${SPEAKER_MAC:-}"
SERVICE_TYPE="${SERVICE_TYPE:-auto}"
WITH_SOLOIST="${WITH_SOLOIST:-yes}"
SOLOIST_VOLUME="${SOLOIST_VOLUME:-70}"

[[ "$AIRPLAY_NAME$SPOTIFY_NAME" != *'"'* ]] || die "Names must not contain double quotes."
[[ "$SERVICE_TYPE" == auto || "$SERVICE_TYPE" == classic ]] || die "SERVICE_TYPE must be auto or classic."
[[ -z "$SPEAKER_MAC" || "$SPEAKER_MAC" =~ ^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$ ]] || die "SPEAKER_MAC looks wrong: $SPEAKER_MAC"
[[ "$SOLOIST_VOLUME" =~ ^[0-9]+$ ]] || die "SOLOIST_VOLUME must be a number 0-100."

# Render a template: replaces @KEY@ placeholders without sed-escaping issues.
render() {
  local content
  content="$(<"$1")"
  content="${content//@AIRPLAY_NAME@/$AIRPLAY_NAME}"
  content="${content//@SPOTIFY_NAME@/$SPOTIFY_NAME}"
  content="${content//@SERVICE_TYPE@/$SERVICE_TYPE}"
  content="${content//@SPEAKER_MAC@/$SPEAKER_MAC}"
  content="${content//@SOLOIST_VOLUME@/$SOLOIST_VOLUME}"
  printf '%s\n' "$content"
}

UNIT_DIR="$HOME/.config/systemd/user"
mkdir -p "$UNIT_DIR" "$HOME/.local/bin" "$SRC_DIR"

# --------------------------------------------------------------------------
log "1/8 Packages"
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth pulseaudio-utils \
  alsa-utils sox avahi-daemon avahi-utils bluez curl git \
  build-essential autoconf automake libtool pkg-config xxd \
  libpopt-dev libconfig-dev libasound2-dev libavahi-client-dev libssl-dev \
  libsoxr-dev libplist-dev libplist-utils libsodium-dev libgcrypt20-dev uuid-dev \
  libavutil-dev libavcodec-dev libavformat-dev libswresample-dev \
  libpulse-dev libpipewire-0.3-dev

# --------------------------------------------------------------------------
log "2/8 PipeWire: Bluetooth without a console seat + keep services running at boot"
mkdir -p "$HOME/.config/wireplumber/wireplumber.conf.d"
install -m 644 "$REPO_DIR/config/wireplumber/80-headless-bluez.conf" \
  "$HOME/.config/wireplumber/wireplumber.conf.d/"
sudo loginctl enable-linger "$USER"
systemctl --user restart wireplumber pipewire pipewire-pulse || true

# --------------------------------------------------------------------------
log "3/8 nqptp (AirPlay 2 timing)"
if [[ "${FORCE_BUILD:-0}" == 1 || ! -x /usr/local/bin/nqptp ]]; then
  [[ -d "$SRC_DIR/nqptp/.git" ]] || git clone https://github.com/mikebrady/nqptp.git "$SRC_DIR/nqptp"
  ( cd "$SRC_DIR/nqptp" && git pull --ff-only && autoreconf -fi \
    && ./configure --with-systemd-startup && make && sudo make install )
else
  echo "nqptp already installed (FORCE_BUILD=1 to rebuild)"
fi
sudo systemctl enable --now nqptp

# --------------------------------------------------------------------------
log "4/8 shairport-sync (AirPlay receiver, native PipeWire output)"
needs_build=1
if [[ -x /usr/local/bin/shairport-sync ]] \
   && /usr/local/bin/shairport-sync -h 2>/dev/null | grep -qx '[[:space:]]*pipewire'; then
  needs_build=0
fi
if [[ "${FORCE_BUILD:-0}" == 1 || $needs_build == 1 ]]; then
  [[ -d "$SRC_DIR/shairport-sync/.git" ]] || git clone https://github.com/mikebrady/shairport-sync.git "$SRC_DIR/shairport-sync"
  (
    cd "$SRC_DIR/shairport-sync"
    git pull --ff-only
    make clean >/dev/null 2>&1 || true
    autoreconf -fi
    # NOTE: the PulseAudio flag is --with-pulseaudio (not --with-pa) in 5.x.
    ./configure --sysconfdir=/etc --with-pipewire --with-pulseaudio --with-alsa \
      --with-soxr --with-avahi --with-ssl=openssl --with-airplay-2 2>&1 | tee /tmp/airpi-configure.log
    if grep -q "unrecognized options" /tmp/airpi-configure.log; then
      die "configure rejected an option (see /tmp/airpi-configure.log)"
    fi
    make -j2            # -j2: 1 GB boards can run out of memory with -j4
    sudo make install
  )
else
  echo "shairport-sync with PipeWire backend already installed (FORCE_BUILD=1 to rebuild)"
fi
/usr/local/bin/shairport-sync -h 2>/dev/null | grep -qx '[[:space:]]*pipewire' \
  || die "shairport-sync was built without the pipewire backend"
# A distro/system unit would run as another user that can't reach our PipeWire.
sudo systemctl disable --now shairport-sync 2>/dev/null || true

if [[ -f /etc/shairport-sync.conf ]] && ! grep -q "Managed by airpi" /etc/shairport-sync.conf; then
  sudo cp /etc/shairport-sync.conf "/etc/shairport-sync.conf.bak.$(date +%s)"
fi
render "$REPO_DIR/config/shairport-sync.conf.tmpl" | sudo tee /etc/shairport-sync.conf >/dev/null

# --------------------------------------------------------------------------
log "5/8 Network: advertise over IPv4 only, disable Wi-Fi power saving"
# AirPlay 2 hands nqptp only the RTSP peer address; senders using IPv6 privacy
# addresses then send PTP from a different address and no clock is found.
sudo sed -i -E 's/^#?use-ipv6=.*/use-ipv6=no/; s/^#?publish-aaaa-on-ipv4=.*/publish-aaaa-on-ipv4=no/' \
  /etc/avahi/avahi-daemon.conf
sudo systemctl restart avahi-daemon
if command -v nmcli >/dev/null; then
  wifi_con="$(nmcli -t -f NAME,TYPE connection show --active | awk -F: '$2=="802-11-wireless"{print $1; exit}')"
  if [[ -n "$wifi_con" ]]; then
    sudo nmcli connection modify "$wifi_con" 802-11-wireless.powersave 2
    echo "Wi-Fi power saving disabled for '$wifi_con' (applies after reconnect/reboot)"
  fi
fi

# --------------------------------------------------------------------------
log "6/8 AirPlay service"
render "$REPO_DIR/systemd/shairport-sync.service.tmpl" > "$UNIT_DIR/shairport-sync.service"
systemctl --user daemon-reload
systemctl --user enable shairport-sync
systemctl --user restart shairport-sync

# --------------------------------------------------------------------------
log "7/8 Spotify Soloist"
if [[ "$WITH_SOLOIST" == yes ]]; then
  # raspotify/librespot is refused audio keys by Spotify; don't run both.
  systemctl --user disable --now spotify-connect 2>/dev/null || true
  sudo systemctl disable --now raspotify 2>/dev/null || true

  [[ -x /usr/local/bin/soloist ]] || "$REPO_DIR/scripts/update-soloist.sh"

  key_file="$HOME/.config/soloist/env"
  repo_key="$REPO_DIR/.config/.env"   # git-ignored; copied here by deploy.sh
  if [[ -f "$repo_key" ]] && grep -q '^SOLOIST_API_KEY=.' "$repo_key"; then
    mkdir -p "$(dirname "$key_file")"
    install -m 600 "$repo_key" "$key_file"
    echo "API key installed from .config/.env"
  fi
  if [[ ! -s "$key_file" ]] || ! grep -q '^SOLOIST_API_KEY=.' "$key_file"; then
    mkdir -p "$(dirname "$key_file")"
    echo "Create a key at https://developer.spotify.com/dashboard/soloist (Premium account)."
    read -rsp "Paste Soloist API key (input hidden): " key; echo
    [[ -n "$key" ]] || die "No key entered."
    ( umask 077; printf 'SOLOIST_API_KEY=%s\n' "$key" > "$key_file" )
    unset key
  fi
  chmod 600 "$key_file"

  render "$REPO_DIR/systemd/soloist.service.tmpl" > "$UNIT_DIR/soloist.service"
  systemctl --user daemon-reload
  systemctl --user enable soloist
  systemctl --user restart soloist
else
  echo "Skipped (WITH_SOLOIST=$WITH_SOLOIST)"
fi

# --------------------------------------------------------------------------
log "8/8 Speaker auto-reconnect"
if [[ -n "$SPEAKER_MAC" ]]; then
  install -m 755 "$REPO_DIR/scripts/bt-reconnect.sh" "$HOME/.local/bin/airpi-bt-reconnect"
  bluetoothctl trust "$SPEAKER_MAC" >/dev/null 2>&1 || warn "Could not trust $SPEAKER_MAC (pair it first, see README)"
  render "$REPO_DIR/systemd/airpi-bt-reconnect.service.tmpl" > "$UNIT_DIR/airpi-bt-reconnect.service"
  install -m 644 "$REPO_DIR/systemd/airpi-bt-reconnect.timer" "$UNIT_DIR/"
  systemctl --user daemon-reload
  systemctl --user enable --now airpi-bt-reconnect.timer
  # Restarting PipeWire (step 2) drops the speaker's audio sink while the BT
  # link stays up; reconnect so the bluez_output sink comes back.
  if bluetoothctl info "$SPEAKER_MAC" 2>/dev/null | grep -q "Connected: yes"; then
    bluetoothctl disconnect "$SPEAKER_MAC" >/dev/null 2>&1 || true
    sleep 3
  fi
  timeout 15 bluetoothctl connect "$SPEAKER_MAC" >/dev/null 2>&1 \
    || warn "Could not connect $SPEAKER_MAC (is the speaker on?)"
else
  echo "Skipped: set SPEAKER_MAC in airpi.env after pairing, then re-run."
fi

# --------------------------------------------------------------------------
log "Done. Health check:"
sleep 3
"$REPO_DIR/scripts/doctor.sh" || true
cat <<EOF

Next:
  AirPlay : iPhone/Mac -> AirPlay -> "$AIRPLAY_NAME"
  Spotify : Spotify app -> devices -> "$SPOTIFY_NAME"  (first selection pairs your account)
  Check   : $REPO_DIR/scripts/doctor.sh   (run while music plays)
EOF
