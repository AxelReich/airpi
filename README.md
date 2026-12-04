# airpi

Turn a Raspberry Pi into a Wi-Fi speaker for any Bluetooth speaker:

- **Spotify**: the Pi shows up in the Spotify app as a device (via [Spotify Soloist](https://developer.spotify.com/documentation/soloist), Spotify's official headless player). Spotify streams **directly to the Pi**, and your phone is only a remote, so Instagram, YouTube and calls stay on your phone while the music keeps playing. This is the same behavior as Google Home / Chromecast.
- **AirPlay**: the Pi shows up in the iPhone/Mac AirPlay menu (via [shairport-sync](https://github.com/mikebrady/shairport-sync)). It works with any app, but the phone streams its own audio, so other app sounds follow it.

```
Spotify app ──(remote)──▶ Spotify cloud ──▶ soloist ─────────┐
iPhone/Mac ──AirPlay (Wi-Fi)─────────────▶ shairport-sync ───┤
                                                             ▼
                                         PipeWire ──Bluetooth A2DP──▶ speaker
```

Tested on: Raspberry Pi 5 (1 GB), Raspberry Pi OS Lite 64-bit (Debian trixie), Bose SoundLink Flex, iPhone.

## Requirements

- Raspberry Pi with Bluetooth and Wi-Fi (Pi 3/4/5/Zero 2 W), **64-bit** Raspberry Pi OS Lite
- A Bluetooth speaker
- For Spotify: a **Premium** account and a Soloist API key from <https://developer.spotify.com/dashboard/soloist>

## Install

On the Pi, over SSH:

```bash
git clone <this repo> ~/airpi && cd ~/airpi
cp airpi.env.example airpi.env
nano airpi.env            # names, speaker MAC (after pairing, see below)
./install.sh              # ~20 min on first run (builds from source)
```

The installer asks for your Soloist API key once and stores it in `~/.config/soloist/env` (mode 600) on the Pi.

**Deploying from your computer instead:** put the key in `.config/.env` (git-ignored) as `SOLOIST_API_KEY=...`, then run `./deploy.sh` (or `PI=user@host.local ./deploy.sh`). It rsyncs the repo, including the git-ignored `airpi.env` and `.config/.env`, to `~/airpi` on the Pi and runs the installer there.

### Pairing the speaker (one time)

Put the speaker in pairing mode, then:

```bash
bluetoothctl
  power on
  agent on
  default-agent
  scan on          # wait for your speaker
  scan off
  pair XX:XX:XX:XX:XX:XX
  trust XX:XX:XX:XX:XX:XX
  connect XX:XX:XX:XX:XX:XX
  exit
```

Use the **classic** Bluetooth entry, the one whose `bluetoothctl info` shows `Audio Sink` UUIDs. Many speakers also advertise an `LE-...` entry with a different MAC, which won't carry audio. Put the MAC in `airpi.env` as `SPEAKER_MAC` and re-run `./install.sh` to enable auto-reconnect.

Disconnect your phone from the speaker first. Many speakers only play one source at a time.

## Daily use

| You want | Do this |
|---|---|
| Spotify on the speaker, phone free | Spotify → devices icon → **"Bose Spotify"** |
| Any app's audio on the speaker | Control Center → AirPlay → **"Bose"** |
| Check what's playing / why it's silent | `./scripts/doctor.sh` |

The speaker must be **on**. The `airpi-bt-reconnect` timer reconnects it within about 30 s after you switch it on. Most speakers auto-power-off after idle time; check the speaker's app for an auto-off setting, and keep it on its charger if it's always on.

## Maintenance

- **Soloist builds expire after 90 days** (the service stops with exit code 10, and `doctor.sh` tells you). Update with:
  ```bash
  ./scripts/update-soloist.sh
  ```
- System updates: `sudo apt update && sudo apt full-upgrade -y`
- Rebuild AirPlay components: `FORCE_BUILD=1 ./install.sh`

## What the installer configures (and why)

| Change | Why |
|---|---|
| `~/.config/wireplumber/wireplumber.conf.d/80-headless-bluez.conf` → `monitor.bluez.seat-monitoring = disabled` | WirePlumber only enables Bluetooth audio for a user logged in at the console. Over SSH you get `br-connection-profile-unavailable`. |
| `loginctl enable-linger $USER` | Starts your user services (PipeWire, shairport-sync, soloist) at boot without anyone logged in. |
| shairport-sync built with `--with-pipewire`, `output_backend = "pipewire"` | The ALSA backend through `pipewire-alsa` produced **pure silence** (connected, linked, volume 1.0, peak amplitude 0). |
| shairport-sync and soloist as **user** services | System services run as other users that can't reach your PipeWire/Bluetooth session. |
| Avahi `use-ipv6=no` | AirPlay 2 clock sync failed when senders connected over IPv6 privacy addresses. |
| Wi-Fi power saving off | Recommended by shairport-sync for Pis; prevents dropped timing packets. |
| raspotify/librespot disabled | Spotify refuses audio keys to librespot (`error audio key 0 1`, [librespot#1649](https://github.com/librespot-org/librespot/issues/1649)). Soloist replaces it. |

## Troubleshooting

Run `./scripts/doctor.sh` **while something is playing**. It checks each hop and reports the first broken one.

- **Spotify app: Instagram takes over the music when using AirPlay.** Expected: Spotify's iOS app AirPlays the whole phone's audio. Use the **"Bose Spotify"** device (Soloist) instead.
- **Mac plays to AirPlay "Bose" but it's silent; logs show `No NQPTP master clock`.** Some macOS versions never send the AirPlay 2 clock (PTP Sync). Set `SERVICE_TYPE="classic"` in `airpi.env` and re-run the installer. You lose AirPlay 2 multi-room.
- **"Front center" test clips the first word.** The Bluetooth sink sleeps when idle and takes about 0.5 s to wake. Harmless.
- **Speaker controls (pause/skip) don't affect the phone.** Not wired up. The buttons talk to the Pi, not the phone.

Live logs:
```bash
journalctl _SYSTEMD_USER_UNIT=shairport-sync.service -f
journalctl _SYSTEMD_USER_UNIT=soloist.service -f
```

## Uninstall

```bash
systemctl --user disable --now soloist shairport-sync airpi-bt-reconnect.timer
rm ~/.config/systemd/user/{soloist,shairport-sync,airpi-bt-reconnect}.service ~/.config/systemd/user/airpi-bt-reconnect.timer
sudo systemctl disable --now nqptp
```
