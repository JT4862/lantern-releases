#!/bin/bash
# Lantern for Linux (2026-12-10): your own Raspberry Pi, or any Debian-family Linux computer (Raspberry
# Pi OS, Debian, Ubuntu), 64-bit ARM or Intel/AMD. Run as yourself, not root; it asks for sudo where it
# must (packages, serial-port access, running when nobody is logged in, port 80).
#
#   curl -fsSL https://raw.githubusercontent.com/JT4862/lantern-releases/main/install.sh | bash
#   bash lantern-install.sh [--channel stable|beta] [--callsign K1ABC] [--grid FN42] [--radio none|ask]
#                           [--transcription yes|no] [--yes] [--port 3001]
#
# --yes answers every question with its default (no radio; transcription off): for scripted installs.
# What it puts where:
#   ~/.local/node        Node.js (official build, checksum checked)
#   ~/lantern            Lantern, from the channel's package (checksum checked); data in ~/lantern/data
#   ~/radio-node         the programs that talk to radios, plus the updater
#   ~/.config/lantern    update settings (channel, install by itself)
#   ~/.config/systemd/user   Lantern's services: server, pass-through (lantern.local), updater, radio
# Run it again to repair an install; it never touches ~/lantern/data or an existing ~/lantern/.env.
set -euo pipefail

RELEASES="${LANTERN_RELEASES_URL:-https://raw.githubusercontent.com/JT4862/lantern-releases/main}"
NODE_MAJOR=26
CHANNEL="${LANTERN_CHANNEL:-beta}"
CALLSIGN=""; GRID=""; RADIO="ask"; TRANSCRIPTION=""; YES=0; PORT=3001
while [ $# -gt 0 ]; do
  case "$1" in
    --channel) CHANNEL="$2"; shift 2 ;;
    --callsign) CALLSIGN="$2"; shift 2 ;;
    --grid) GRID="$2"; shift 2 ;;
    --radio) RADIO="$2"; shift 2 ;;
    --transcription) TRANSCRIPTION="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --yes|-y) YES=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done

say() { printf '\n\033[1m%s\033[0m\n' "$*"; }
die() { printf '\nlantern-install: %s\n' "$*" >&2; exit 1; }
# Questions read the terminal, also when this script arrives through a pipe (curl ... | bash).
ask() { # ask "question" default -> answer
  local q="$1" d="${2:-}" a=""
  if [ "$YES" = 1 ] || ! [ -r /dev/tty ]; then echo "$d"; return; fi
  read -r -p "$q${d:+ [$d]}: " a < /dev/tty || true
  echo "${a:-$d}"
}

# ------------------------------------------------------------------ checks
[ "$(uname -s)" = Linux ] || die "this installer is for Linux (Mac and Windows have their own)"
[ "$(id -u)" != 0 ] || die "run it as the user Lantern will run as, not root (it uses sudo where needed)"
case "$(uname -m)" in
  aarch64|arm64) NODE_ARCH=arm64 ;;
  x86_64|amd64) NODE_ARCH=x64 ;;
  *) die "this computer is $(uname -m): Lantern needs 64-bit ARM (Raspberry Pi 4/5 with 64-bit Pi OS) or Intel/AMD" ;;
esac
command -v sudo >/dev/null || die "sudo is needed"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
if [ -e "$HOME/lantern" ] && [ ! -f "$HOME/lantern/lantern-version.json" ]; then
  # shellcheck disable=SC2088 # a message, not a path
  die "~/lantern is already there and wasn't installed by this installer (set up by hand?): move it away first"
fi

say "Lantern for Linux"
echo "This sets Lantern up for $(id -un) on $(hostname). Your station's data is never sent anywhere."

# ------------------------------------------------------------------ questions first, work after
if [ -z "$CHANNEL" ]; then
  echo
  echo "Updates: Release is the polished, tested version; Beta gets new things first, to help test them."
  CHANNEL="$(ask "Channel (stable or beta)" stable)"
fi
case "$CHANNEL" in stable|beta) ;; release) CHANNEL=stable ;; *) die "channel: stable or beta" ;; esac
[ -n "$CALLSIGN" ] || CALLSIGN="$(ask "Your callsign" N0CALL)"
CALLSIGN="$(echo "$CALLSIGN" | tr '[:lower:]' '[:upper:]')"
[[ "$CALLSIGN" =~ ^[A-Z0-9/]{3,12}$ ]] || die "that callsign doesn't look right: $CALLSIGN"
[ -n "$GRID" ] || GRID="$(ask "Your grid square (e.g. EN53)" FN31)"
[[ "$GRID" =~ ^[A-Ra-r]{2}[0-9]{2}([A-Xa-x]{2})?$ ]] || die "that grid square doesn't look right: $GRID"
if [ -z "$TRANSCRIPTION" ]; then
  echo
  echo "Transcription turns what's heard on the air into text (net logging, AI LISTEN), on this computer."
  echo "It adds about 400 MB and works best on a Raspberry Pi 5 or a PC."
  TRANSCRIPTION="$(ask "Set up transcription (yes or no)" no)"
fi
case "$TRANSCRIPTION" in yes|y) TRANSCRIPTION=yes ;; *) TRANSCRIPTION=no ;; esac

# ------------------------------------------------------------------ system packages
say "System packages"
if command -v apt-get >/dev/null; then
  # libhamlib-utils: rigctl/rigctld, for radios Lantern has no driver of its own for (Settings > Radio).
  # libatomic1: Node needs it and a minimal Ubuntu doesn't have it (found 2026-12-11 by the install test on a
  # fresh container; GitHub's runner image happened to ship it, so it never showed).
  pkgs=(curl ca-certificates xz-utils python3 python3-venv alsa-utils avahi-daemon python3-dbus libhamlib-utils libatomic1)
  missing=()
  for p in "${pkgs[@]}"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
  if [ ${#missing[@]} -gt 0 ]; then
    echo "installing: ${missing[*]}"
    # Tried again after a wait (2026-12-16): while Ubuntu updates its download servers, the package list and the
    # packages don't match for a few minutes ("Mirror sync in progress?", 404), and one miss ended the install.
    for try in 1 2 3 4 5; do
      if sudo apt-get update -qq &&
        sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" >/dev/null; then
        break
      fi
      if [ "$try" = 5 ]; then
        echo "The system packages couldn't be installed (the reason is above). Run the installer again later: it picks up where it stopped." >&2
        exit 1
      fi
      echo "That didn't work (try $try of 5). Trying again in 60 seconds."
      sleep 60
    done
  else
    echo "all there"
  fi
else
  echo "not a Debian-family system: make sure these are installed: curl, xz, python3 (with venv), alsa-utils (arecord), avahi"
fi
# Radios' serial ports and sound cards: the groups this user needs (in effect after the next login/reboot).
REGROUP=0
for g in dialout audio; do
  if getent group "$g" >/dev/null && ! id -nG | tr ' ' '\n' | grep -qx "$g"; then
    sudo usermod -aG "$g" "$(id -un)"; REGROUP=1
  fi
done

# ------------------------------------------------------------------ Node.js
say "Node.js $NODE_MAJOR"
NODE="$HOME/.local/node/bin/node"
if [ -x "$NODE" ] && [ "$("$NODE" -p 'process.versions.node.split(".")[0]')" -ge "$NODE_MAJOR" ]; then
  echo "already there: $("$NODE" -v)"
else
  base="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
  sums="$(curl -fsSL "$base/SHASUMS256.txt")"
  file="$(echo "$sums" | awk '{print $2}' | grep -E "^node-v[0-9.]+-linux-${NODE_ARCH}\.tar\.xz$" | head -1)"
  [ -n "$file" ] || die "no Node.js $NODE_MAJOR build for linux-$NODE_ARCH"
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/$file" "$base/$file"
  want="$(echo "$sums" | awk -v f="$file" '$2 == f {print $1}')"
  [ "$(sha256sum "$tmp/$file" | cut -d' ' -f1)" = "$want" ] || die "the Node.js download's checksum doesn't match"
  mkdir -p "$HOME/.local"
  [ -d "$HOME/.local/node" ] && mv "$HOME/.local/node" "$tmp/node-old"
  mkdir -p "$HOME/.local/node"
  tar -xJf "$tmp/$file" -C "$HOME/.local/node" --strip-components=1
  echo "installed $("$NODE" -v)"
fi
export PATH="$HOME/.local/node/bin:$PATH"

# ------------------------------------------------------------------ Lantern itself
say "Lantern ($CHANNEL channel)"
channels="$(curl -fsSL "$RELEASES/channels.json")" || die "can't reach Lantern's releases (online?)"
pick() { echo "$channels" | node -e 'let s="";process.stdin.on("data",d=>s+=d).on("end",()=>{const e=JSON.parse(s)[process.argv[1]];if(e)console.log([e.version,e.url,e.sha256].join(" "))})' "$1"; }
offer="$(pick "$CHANNEL")"
if [ -z "$offer" ] && [ "$CHANNEL" = stable ]; then
  echo "there's no release on the stable channel yet: using beta (you can switch in Settings > Updates)"
  CHANNEL=beta; offer="$(pick beta)"
fi
[ -n "$offer" ] || die "nothing published on the $CHANNEL channel"
read -r VERSION URL SHA <<< "$offer"
if [ -f "$HOME/lantern/lantern-version.json" ]; then
  echo "already installed: $(node -p 'require(process.argv[1]).version' "$HOME/lantern/lantern-version.json") (the updater keeps it current)"
else
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/lantern.tar.gz" "$URL"
  [ "$(sha256sum "$tmp/lantern.tar.gz" | cut -d' ' -f1)" = "$SHA" ] || die "the Lantern download's checksum doesn't match"
  tar -xzf "$tmp/lantern.tar.gz" -C "$tmp"
  mv "$tmp/lantern" "$HOME/lantern"
  echo "installed $VERSION"
fi
echo "installing Lantern's dependencies (a minute or two)"
(cd "$HOME/lantern" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error)

# The radio programs and the updater live in ~/radio-node (the updater keeps them current too).
mkdir -p "$HOME/radio-node"
cp "$HOME"/lantern/radio-node/*.py "$HOME"/lantern/radio-node/*.sh "$HOME/radio-node/"

# ------------------------------------------------------------------ settings
say "Settings"
CONF_RN="$HOME/.config/radio-node"; CONF_L="$HOME/.config/lantern"
mkdir -p "$CONF_RN" "$CONF_L"
if [ ! -s "$CONF_RN/token" ]; then # the radios' key to this Lantern: made here, never shown
  (umask 077; python3 -c 'import secrets; print(secrets.token_hex(32))' > "$CONF_RN/token")
fi
ENV="$HOME/lantern/.env"
if [ ! -f "$ENV" ]; then
  cp "$HOME/lantern/.env.example" "$ENV"
  chmod 600 "$ENV"
  setenv() { # setenv KEY value: replace the line, or add it
    if grep -q "^$1=" "$ENV"; then
      python3 - "$ENV" "$1" "$2" <<'PY'
import sys
path, key, value = sys.argv[1:]
lines = open(path).read().splitlines()
open(path, "w").write("\n".join(f"{key}={value}" if l.startswith(key + "=") else l for l in lines) + "\n")
PY
    else
      echo "$1=$2" >> "$ENV"
    fi
  }
  setenv CALLSIGN "$CALLSIGN"
  setenv LOCATOR "$(echo "${GRID:0:2}" | tr '[:lower:]' '[:upper:]')${GRID:2:2}$(echo "${GRID:4}" | tr '[:upper:]' '[:lower:]')"
  setenv PORT "$PORT"
  setenv TZ "$(timedatectl show -p Timezone --value 2>/dev/null || cat /etc/timezone 2>/dev/null || echo UTC)"
  setenv AUTO_UPDATE_ENABLED false # the original HamClock's git updater: Lantern's own updater does this
  setenv STATION_CONTROL_ENABLED 1
  setenv STATION_NET_ENABLED 1
  setenv STATION_NODE_TOKEN "$(cat "$CONF_RN/token")"
  [ "$TRANSCRIPTION" = yes ] && setenv WHISPER_URL "http://127.0.0.1:8179/inference"
  echo "wrote ~/lantern/.env (callsign $CALLSIGN, grid $GRID)"
else
  echo "keeping your ~/lantern/.env"
fi
[ -f "$CONF_L/update.json" ] || printf '{"channel": "%s", "auto": true}\n' "$CHANNEL" > "$CONF_L/update.json"

# ------------------------------------------------------------------ a radio (optional)
UNITS=(lantern-server lantern-proxy lantern-name)
TIMERS=(lantern-update)
if [ "$RADIO" = ask ] && [ "$YES" = 0 ] && [ -r /dev/tty ]; then
  ports=(/dev/serial/by-id/*)
  if [ -e "${ports[0]}" ]; then
    say "A radio"
    echo "Serial devices found (a radio's CAT port is usually the first of a pair, 'if00'):"
    for i in "${!ports[@]}"; do echo "  $((i + 1))) $(basename "${ports[$i]}")"; done
    n="$(ask "Which is your radio's CAT port (number, or Enter to skip)" "")"
    if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le "${#ports[@]}" ]; then
      echo "Radios Lantern knows: 1) Yaesu FT-991A  2) Yaesu FTDX10"
      m="$(ask "Which radio" 1)"
      case "$m" in 2) model=FTDX10 ;; *) model=FT-991A ;; esac
      if [ ! -f "$CONF_RN/config.json" ]; then
        python3 - "$CONF_RN/config.json" "${ports[$((n - 1))]}" "$model" "$PORT" <<'PY'
import json, sys
path, port, model, http = sys.argv[1:]
json.dump({"server": f"http://127.0.0.1:{http}", "token_file": "~/.config/radio-node/token",
           "port": port, "model": model, "interval": 0.25}, open(path, "w"), indent=1)
PY
        echo "radio: $model on $(basename "${ports[$((n - 1))]}") (~/.config/radio-node/config.json)"
      else
        echo "keeping your ~/.config/radio-node/config.json"
      fi
    fi
  else
    echo "(no serial devices found: plug a radio in any time, then Settings > Radio in Lantern)"
  fi
fi
# Always: with no radio set up they wait, and Settings > Radio connects one any time (2026-12-10).
UNITS+=(radio-node audio-node)

# ------------------------------------------------------------------ transcription (optional)
if [ "$TRANSCRIPTION" = yes ]; then
  say "Transcription"
  VENV="$HOME/radio-node/.venv-whisper"
  [ -x "$VENV/bin/python" ] || python3 -m venv "$VENV"
  "$VENV/bin/pip" install -q --upgrade pip
  # Whisper, and Moonshine, which takes over once its model pack arrives (whisper_node.py, 2026-12-11)
  "$VENV/bin/pip" install -q faster-whisper moonshine-voice
  echo "ready; its trained model arrives with the updater below"
  UNITS+=(whisper-node)
fi

# ------------------------------------------------------------------ services
say "Services"
SD="$HOME/.config/systemd/user"
mkdir -p "$SD"
for u in "${UNITS[@]}"; do cp "$HOME/lantern/radio-node/$u.service" "$SD/"; done
for t in "${TIMERS[@]}"; do cp "$HOME/lantern/radio-node/$t.service" "$HOME/lantern/radio-node/$t.timer" "$SD/"; done
# Port 80 for http://lantern.local with no port to type (one sysctl line), and Lantern running with
# nobody logged in (linger). Both once, with sudo.
[ "$(cat /proc/sys/net/ipv4/ip_unprivileged_port_start 2>/dev/null || echo 1024)" -le 80 ] || sudo bash "$HOME/radio-node/lantern-port80.sh" >/dev/null
# (Already on, as on the Pi image's first boot: no sudo, so no password.)
[ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" = yes ] || sudo loginctl enable-linger "$(id -un)"
for i in $(seq 1 20); do [ -S "$XDG_RUNTIME_DIR/bus" ] && break; sleep 0.5; done
systemctl --user daemon-reload
for u in "${UNITS[@]}"; do systemctl --user enable --now "$u.service" >/dev/null 2>&1 || echo "  ($u did not start: systemctl --user status $u)"; done
for t in "${TIMERS[@]}"; do systemctl --user enable --now "$t.timer" >/dev/null 2>&1; done

# ------------------------------------------------------------------ is it up?
say "Checking"
ok=0
for i in $(seq 1 45); do
  if curl -fs -o /dev/null "http://127.0.0.1:$PORT/api/health"; then ok=1; break; fi
  sleep 2
done
[ "$ok" = 1 ] || die "Lantern didn't answer on port $PORT: journalctl --user -u lantern-server -n 50"
echo "Lantern answers."
echo "Fetching the trained models for the $CHANNEL channel"
python3 "$HOME/radio-node/lantern_update.py" >/dev/null 2>&1 || true

say "Done: Lantern $(node -p 'require(process.argv[1]).version' "$HOME/lantern/lantern-version.json") on the $CHANNEL channel"
echo "Open it from a phone, tablet or computer on this network:"
echo "    http://lantern.local      (or http://$(hostname).local)"
echo "It checks for updates every 6 hours and installs them itself (Settings > Updates)."
[ "$REGROUP" = 1 ] && echo "Reboot once so the radio programs get access to serial ports and sound cards."
[ -f "$CONF_RN/config.json" ] || echo "To add a radio later: plug it in, then Settings > Connect a radio in Lantern."
exit 0
