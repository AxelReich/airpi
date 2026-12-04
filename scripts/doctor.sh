#!/usr/bin/env bash
# Health check: walks the audio chain hop by hop and says where it breaks.
# Run while something is playing to also see WHICH path is active
# (AirPlay = shairport-sync, Spotify = soloist) and whether real audio
# (not silence) reaches the speaker.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
[[ -f "$REPO_DIR/airpi.env" ]] && source "$REPO_DIR/airpi.env"
SPEAKER_MAC="${SPEAKER_MAC:-}"

ok()   { printf '  \033[32m✔\033[0m %s\n' "$*"; }
bad()  { printf '  \033[31m✘\033[0m %s\n' "$*"; FAILED=1; }
info() { printf '  · %s\n' "$*"; }
FAILED=0

echo "1. Bluetooth speaker"
if [[ -n "$SPEAKER_MAC" ]]; then
  if bluetoothctl info "$SPEAKER_MAC" 2>/dev/null | grep -q "Connected: yes"; then
    ok "connected ($SPEAKER_MAC)"
  else
    bad "not connected: turn the speaker on, or: bluetoothctl connect $SPEAKER_MAC"
  fi
else
  info "SPEAKER_MAC not set in airpi.env; skipping"
fi

echo "2. Audio server (PipeWire)"
for u in pipewire pipewire-pulse wireplumber; do
  if systemctl --user is-active --quiet "$u"; then ok "$u running"; else bad "$u not running"; fi
done
sink="$(pactl list short sinks 2>/dev/null | awk '/bluez_output/ {print $2; exit}')"
if [[ -n "$sink" ]]; then ok "speaker sink: $sink"; else bad "no bluez_output sink (speaker not connected, or WirePlumber BT disabled)"; fi

echo "3. AirPlay receiver"
if systemctl is-active --quiet nqptp; then ok "nqptp running (AirPlay 2 clock)"; else info "nqptp not running (only needed for AirPlay 2)"; fi
if systemctl --user is-active --quiet shairport-sync; then ok "shairport-sync running"; else bad "shairport-sync not running: systemctl --user restart shairport-sync"; fi
if command -v avahi-browse >/dev/null; then
  if timeout 5 avahi-browse -rpt _raop._tcp 2>/dev/null | grep -q "^=.*$(hostname)"; then
    ok "advertised on the network (_raop._tcp)"
  else
    bad "not advertised via mDNS (is avahi-daemon running?)"
  fi
fi

echo "4. Spotify (Soloist)"
if systemctl --user is-enabled --quiet soloist 2>/dev/null; then
  if systemctl --user is-active --quiet soloist; then
    ok "soloist running"
  else
    code="$(systemctl --user show soloist -p ExecMainStatus --value 2>/dev/null)"
    if [[ "$code" == "10" ]]; then
      bad "soloist build expired: run scripts/update-soloist.sh"
    else
      bad "soloist not running (exit $code): journalctl _SYSTEMD_USER_UNIT=soloist.service -n 30"
    fi
  fi
else
  info "soloist not installed/enabled"
fi

echo "5. What is playing right now"
streams="$(wpctl status 2>/dev/null | sed -n '/Audio/,/Video/{/Streams:/,/Video/p}' | grep -E '^\s+[0-9]+\.' || true)"
if [[ -z "$streams" ]]; then
  info "no active streams (nothing playing)"
else
  echo "$streams" | grep -qi shairport && ok "AirPlay stream active (shairport-sync)"
  echo "$streams" | grep -qiE 'soloist|spotify' && ok "Spotify stream active (soloist)"
  echo "$streams" | grep -viE 'shairport|soloist|spotify|output_|input_' | sed 's/^/  · other stream: /'
fi

if [[ -n "$sink" ]] && command -v sox >/dev/null; then
  tmp="$(mktemp)"
  timeout 3 parec -d "${sink}.monitor" --raw --format=s16le --rate=48000 --channels=2 >"$tmp" 2>/dev/null
  peak="$(sox -t raw -r 48000 -e signed -b 16 -c 2 "$tmp" -n stat 2>&1 | awk '/Maximum amplitude/ {print $3}')"
  rm -f "$tmp"
  if [[ -n "$peak" ]] && awk "BEGIN{exit !($peak > 0.001)}"; then
    ok "real audio reaching the speaker (peak $peak)"
  else
    info "silence at the speaker (peak ${peak:-n/a}); fine if nothing is playing"
  fi
fi

echo
if [[ "$FAILED" == 0 ]]; then echo "All checks passed."; else echo "Some checks failed (✘ above)."; fi
exit "$FAILED"
