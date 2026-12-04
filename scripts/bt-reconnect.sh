#!/usr/bin/env bash
# Usage: airpi-bt-reconnect <SPEAKER_MAC>
# Connects the speaker if it is powered on but not connected. Cheap no-op when
# already connected, so it is safe to run from a frequent timer.
set -uo pipefail

mac="${1:?usage: $0 <SPEAKER_MAC>}"

if bluetoothctl info "$mac" 2>/dev/null | grep -q "Connected: yes"; then
  exit 0
fi

# Speaker off or out of range is normal; don't fail the unit for it.
if timeout 15 bluetoothctl connect "$mac" >/dev/null 2>&1; then
  echo "reconnected $mac"
fi
exit 0
