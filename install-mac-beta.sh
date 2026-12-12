#!/bin/bash
# Lantern for a Mac (2026-12-10): Apple Silicon or Intel, macOS 13 or newer. Run as yourself, in
# Terminal; it never needs your password.
#
#   curl -fsSL https://raw.githubusercontent.com/JT4862/lantern-releases/main/install-mac.sh | bash
#   bash lantern-install-mac.sh [--channel stable|beta] [--callsign K1ABC] [--grid FN42] [--radio none|ask]
#                               [--transcription yes|no] [--yes] [--port 3001]
#
# --yes answers every question with its default (no radio; transcription off).
# What it puts where (all in your home folder; nothing system-wide):
#   ~/.local/node, ~/.local/python    Node.js and Python (official builds, checksums checked)
#   ~/lantern                         Lantern, from the channel's package (checksum checked); data in ~/lantern/data
#   ~/radio-node                      the programs that talk to radios, the updater, and their Python (.venv)
#   ~/.config/lantern                 update settings
#   ~/Library/LaunchAgents/cloud.lanternradio.*.plist   Lantern's services (logs: ~/Library/Logs/Lantern)
# Run it again to repair an install; it never touches ~/lantern/data or an existing ~/lantern/.env.
# Works with the bash every Mac has (3.2).
set -euo pipefail

RELEASES="${LANTERN_RELEASES_URL:-https://raw.githubusercontent.com/JT4862/lantern-releases/main}"
NODE_MAJOR=26
# Python, from python-build-standalone (a self-contained build: a Mac has no Python of its own).
PY_RELEASE=20261208
PY_VERSION=3.13.18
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
ask() { # ask "question" default -> answer; reads the terminal, also through curl ... | bash
  local q="$1" d="${2:-}" a=""
  if [ "$YES" = 1 ] || ! [ -r /dev/tty ]; then echo "$d"; return; fi
  read -r -p "$q${d:+ [$d]}: " a < /dev/tty || true
  echo "${a:-$d}"
}
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
upper() { echo "$1" | tr '[:lower:]' '[:upper:]'; }

# ------------------------------------------------------------------ checks
[ "$(uname -s)" = Darwin ] || die "this installer is for a Mac (Linux and Windows have their own)"
[ "$(id -u)" != 0 ] || die "run it as yourself, not with sudo"
case "$(uname -m)" in
  arm64) NODE_ARCH=arm64; PY_ARCH=aarch64 ;;
  x86_64) NODE_ARCH=x64; PY_ARCH=x86_64 ;;
  *) die "unknown Mac: $(uname -m)" ;;
esac
if [ -e "$HOME/lantern" ] && [ ! -f "$HOME/lantern/lantern-version.json" ]; then
  # shellcheck disable=SC2088 # a message, not a path
  die "~/lantern is already there and wasn't installed by this installer: move it away first"
fi

say "Lantern for Mac"
echo "This sets Lantern up for $(id -un) on this Mac. Your station's data is never sent anywhere."

# ------------------------------------------------------------------ questions first, work after
if [ -z "$CHANNEL" ]; then
  echo
  echo "Updates: Release is the polished, tested version; Beta gets new things first, to help test them."
  CHANNEL="$(ask "Channel (stable or beta)" stable)"
fi
case "$CHANNEL" in stable|beta) ;; release) CHANNEL=stable ;; *) die "channel: stable or beta" ;; esac
[ -n "$CALLSIGN" ] || CALLSIGN="$(ask "Your callsign" N0CALL)"
CALLSIGN="$(upper "$CALLSIGN")"
[[ "$CALLSIGN" =~ ^[A-Z0-9/]{3,12}$ ]] || die "that callsign doesn't look right: $CALLSIGN"
[ -n "$GRID" ] || GRID="$(ask "Your grid square (e.g. EN53)" FN31)"
[[ "$GRID" =~ ^[A-Ra-r]{2}[0-9]{2}([A-Xa-x]{2})?$ ]] || die "that grid square doesn't look right: $GRID"
if [ -z "$TRANSCRIPTION" ]; then
  echo
  echo "Transcription turns what's heard on the air into text (net logging, AI LISTEN), on this Mac."
  echo "It adds about 400 MB."
  TRANSCRIPTION="$(ask "Set up transcription (yes or no)" no)"
fi
case "$TRANSCRIPTION" in yes|y) TRANSCRIPTION=yes ;; *) TRANSCRIPTION=no ;; esac

# ------------------------------------------------------------------ Node.js
say "Node.js $NODE_MAJOR"
NODE="$HOME/.local/node/bin/node"
if [ -x "$NODE" ] && [ "$("$NODE" -p 'process.versions.node.split(".")[0]')" -ge "$NODE_MAJOR" ]; then
  echo "already there: $("$NODE" -v)"
else
  base="https://nodejs.org/dist/latest-v${NODE_MAJOR}.x"
  sums="$(curl -fsSL "$base/SHASUMS256.txt")"
  file="$(echo "$sums" | awk '{print $2}' | grep -E "^node-v[0-9.]+-darwin-${NODE_ARCH}\.tar\.gz$" | head -1)"
  [ -n "$file" ] || die "no Node.js $NODE_MAJOR build for darwin-$NODE_ARCH"
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/$file" "$base/$file"
  [ "$(sha "$tmp/$file")" = "$(echo "$sums" | awk -v f="$file" '$2 == f {print $1}')" ] || die "the Node.js download's checksum doesn't match"
  mkdir -p "$HOME/.local"
  [ -d "$HOME/.local/node" ] && mv "$HOME/.local/node" "$tmp/node-old"
  mkdir -p "$HOME/.local/node"
  tar -xzf "$tmp/$file" -C "$HOME/.local/node" --strip-components=1
  echo "installed $("$NODE" -v)"
fi
export PATH="$HOME/.local/node/bin:$PATH"

# ------------------------------------------------------------------ Python
say "Python $PY_VERSION"
PY="$HOME/.local/python/bin/python3"
if [ -x "$PY" ] && "$PY" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)'; then
  echo "already there: $("$PY" --version)"
else
  file="cpython-${PY_VERSION}+${PY_RELEASE}-${PY_ARCH}-apple-darwin-install_only.tar.gz"
  base="https://github.com/astral-sh/python-build-standalone/releases/download/${PY_RELEASE}"
  tmp="$(mktemp -d)"
  curl -fsSL -o "$tmp/$file" "$base/$file"
  want="$(curl -fsSL "$base/SHA256SUMS" | awk -v f="$file" '$2 == f {print $1}')"
  [ -n "$want" ] && [ "$(sha "$tmp/$file")" = "$want" ] || die "the Python download's checksum doesn't match"
  [ -d "$HOME/.local/python" ] && mv "$HOME/.local/python" "$tmp/python-old"
  tar -xzf "$tmp/$file" -C "$HOME/.local"   # unpacks as ~/.local/python
  echo "installed $("$PY" --version)"
fi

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
  [ "$(sha "$tmp/lantern.tar.gz")" = "$SHA" ] || die "the Lantern download's checksum doesn't match"
  tar -xzf "$tmp/lantern.tar.gz" -C "$tmp"
  mv "$tmp/lantern" "$HOME/lantern"
  echo "installed $VERSION"
fi
echo "installing Lantern's dependencies (a minute or two)"
(cd "$HOME/lantern" && npm ci --omit=dev --ignore-scripts --no-audit --no-fund --loglevel=error)

# The radio programs, the updater and their Python: ~/radio-node (the updater keeps the programs current).
mkdir -p "$HOME/radio-node"
cp "$HOME"/lantern/radio-node/*.py "$HOME"/lantern/radio-node/*.sh "$HOME/radio-node/"
VENV="$HOME/radio-node/.venv"
[ -x "$VENV/bin/python" ] || "$PY" -m venv "$VENV"
"$VENV/bin/pip" install -q --upgrade pip
"$VENV/bin/pip" install -q sounddevice numpy  # a radio's audio through CoreAudio (mac_audio.py)

# ------------------------------------------------------------------ settings
say "Settings"
CONF_RN="$HOME/.config/radio-node"; CONF_L="$HOME/.config/lantern"
mkdir -p "$CONF_RN" "$CONF_L"
if [ ! -s "$CONF_RN/token" ]; then # the radios' key to this Lantern: made here, never shown
  (umask 077; "$PY" -c 'import secrets; print(secrets.token_hex(32))' > "$CONF_RN/token")
fi
ENV="$HOME/lantern/.env"
if [ ! -f "$ENV" ]; then
  cp "$HOME/lantern/.env.example" "$ENV"
  chmod 600 "$ENV"
  setenv() { # setenv KEY value: replace the line, or add it
    "$PY" - "$ENV" "$1" "$2" <<'PY'
import sys
path, key, value = sys.argv[1:]
lines = open(path).read().splitlines()
if any(l.startswith(key + "=") for l in lines):
    lines = [f"{key}={value}" if l.startswith(key + "=") else l for l in lines]
else:
    lines.append(f"{key}={value}")
open(path, "w").write("\n".join(lines) + "\n")
PY
  }
  setenv CALLSIGN "$CALLSIGN"
  setenv LOCATOR "$(upper "${GRID:0:2}")${GRID:2:2}$(echo "${GRID:4}" | tr '[:upper:]' '[:lower:]')"
  setenv PORT "$PORT"
  setenv TZ "$(readlink /etc/localtime | sed 's|.*/zoneinfo/||')"
  setenv AUTO_UPDATE_ENABLED false # the original HamClock's git updater: Lantern's own updater does this
  setenv STATION_CONTROL_ENABLED 1
  setenv STATION_NET_ENABLED 1
  setenv STATION_NODE_TOKEN "$(cat "$CONF_RN/token")"
  if [ "$TRANSCRIPTION" = yes ]; then setenv WHISPER_URL "http://127.0.0.1:8179/inference"; fi
  echo "wrote ~/lantern/.env (callsign $CALLSIGN, grid $GRID)"
else
  echo "keeping your ~/lantern/.env"
fi
[ -f "$CONF_L/update.json" ] || printf '{"channel": "%s", "auto": true}\n' "$CHANNEL" > "$CONF_L/update.json"

# ------------------------------------------------------------------ a radio (optional)
if [ "$RADIO" = ask ] && [ "$YES" = 0 ] && [ -r /dev/tty ] && [ ! -f "$CONF_RN/config.json" ]; then
  ports=()
  for p in /dev/cu.usbserial* /dev/cu.SLAB_USBtoUART* /dev/cu.usbmodem*; do [ -e "$p" ] && ports+=("$p"); done
  if [ ${#ports[@]} -gt 0 ]; then
    say "A radio"
    echo "Serial ports found (a Yaesu shows two: its CAT port is usually the first):"
    i=1; for p in "${ports[@]}"; do echo "  $i) ${p#/dev/}"; i=$((i + 1)); done
    n="$(ask "Which is your radio's CAT port (number, or Enter to skip)" "")"
    if [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#ports[@]} ]; then
      echo "Radios Lantern knows: 1) Yaesu FT-991A  2) Yaesu FTDX10"
      m="$(ask "Which radio" 1)"
      if [ "$m" = 2 ]; then model=FTDX10; else model=FT-991A; fi
      echo "Its sound card (what macOS calls it; a Yaesu's is usually USB Audio CODEC):"
      "$VENV/bin/python" "$HOME/radio-node/mac_audio.py" --list | "$PY" -c 'import json,sys; [print("  -", d["name"]) for d in json.load(sys.stdin) if d["inputs"]]'
      audio="$(ask "Sound card name" "USB Audio CODEC")"
      "$PY" - "$CONF_RN/config.json" "${ports[$((n - 1))]}" "$model" "$PORT" "$audio" <<'PY'
import json, sys
path, port, model, http, audio = sys.argv[1:]
json.dump({"server": f"http://127.0.0.1:{http}", "token_file": "~/.config/radio-node/token", "port": port,
           "model": model, "audio_device": audio, "interval": 0.25}, open(path, "w"), indent=1)
PY
      echo "radio: $model on ${ports[$((n - 1))]#/dev/}, audio from $audio"
    fi
  else
    echo "(no radio serial ports found: plug a radio in any time, then Settings > Radio in Lantern)"
  fi
fi

# ------------------------------------------------------------------ transcription (optional)
if [ "$TRANSCRIPTION" = yes ]; then
  say "Transcription"
  "$VENV/bin/pip" install -q faster-whisper moonshine-voice  # Moonshine takes over with its model pack
  echo "ready; its trained model arrives with the updater below"
fi

# ------------------------------------------------------------------ services (launchd agents)
say "Services"
AGENTS="$HOME/Library/LaunchAgents"; LOGS="$HOME/Library/Logs/Lantern"
mkdir -p "$AGENTS" "$LOGS"
DOMAIN="gui/$(id -u)"
launchctl print "$DOMAIN" >/dev/null 2>&1 || DOMAIN="user/$(id -u)" # no one logged in at the screen (CI, SSH)
echo "$DOMAIN" > "$CONF_L/launchd-domain"
# agent NAME KIND(keepalive|every:SECONDS) WORKDIR PROGRAM [ARGS...]: write its plist and (re)load it.
agent() {
  local name="$1" kind="$2" dir="$3"; shift 3
  local label="cloud.lanternradio.$name" plist="$AGENTS/cloud.lanternradio.$name.plist" args="" a
  for a in "$@"; do args="$args<string>$a</string>"; done
  local when
  if [ "$kind" = keepalive ]; then
    when="<key>RunAtLoad</key><true/><key>KeepAlive</key><true/><key>ThrottleInterval</key><integer>5</integer>"
  else
    when="<key>StartInterval</key><integer>${kind#every:}</integer>"
  fi
  cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$label</string>
<key>ProgramArguments</key><array>$args</array>
<key>WorkingDirectory</key><string>$dir</string>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>$HOME/.local/node/bin:$VENV/bin:/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin</string><key>HOME</key><string>$HOME</string></dict>
<key>StandardOutPath</key><string>$LOGS/$name.log</string>
<key>StandardErrorPath</key><string>$LOGS/$name.log</string>
$when
</dict></plist>
PLIST
  plutil -lint "$plist" >/dev/null || die "bad service file $plist"
  launchctl bootout "$DOMAIN/$label" >/dev/null 2>&1 || true
  launchctl bootstrap "$DOMAIN" "$plist" || echo "  ($name did not load: see $LOGS/$name.log)"
}
agent lantern-server keepalive "$HOME/lantern" "$NODE" server.js
# Always: with no radio set up they wait, and Settings > Radio connects one any time (2026-12-10).
agent radio-node keepalive "$HOME/radio-node" "$VENV/bin/python" "$HOME/radio-node/radio_node.py"
agent audio-node keepalive "$HOME/radio-node" "$VENV/bin/python" "$HOME/radio-node/audio_node.py"
if [ "$TRANSCRIPTION" = yes ]; then
  agent whisper-node keepalive "$HOME/radio-node" "$VENV/bin/python" "$HOME/radio-node/whisper_node.py"
fi
agent lantern-update every:21600 "$HOME/radio-node" "$VENV/bin/python" "$HOME/radio-node/lantern_update.py"

# ------------------------------------------------------------------ is it up?
say "Checking"
ok=0
for i in $(seq 1 45); do
  if curl -fs -o /dev/null "http://127.0.0.1:$PORT/api/health"; then ok=1; break; fi
  sleep 2
done
[ "$ok" = 1 ] || die "Lantern didn't answer on port $PORT: see $LOGS/lantern-server.log"
echo "Lantern answers."
echo "Fetching the trained models for the $CHANNEL channel"
"$VENV/bin/python" "$HOME/radio-node/lantern_update.py" >/dev/null 2>&1 || true

say "Done: Lantern $(node -p 'require(process.argv[1]).version' "$HOME/lantern/lantern-version.json") on the $CHANNEL channel"
echo "Open it on this Mac:  http://localhost:$PORT/station/"
echo "From a phone or tablet on this network:  http://$(scutil --get LocalHostName 2>/dev/null || hostname -s).local:$PORT/station/"
echo "It checks for updates every 6 hours and installs them itself (Settings > Updates)."
echo "Keep the Mac awake while it's your station: System Settings > Energy (or Battery > Options)."
[ -f "$CONF_RN/config.json" ] || echo "To add a radio later: plug it in, then Settings > Connect a radio in Lantern."
if [ "$YES" = 0 ] && [ -r /dev/tty ]; then open "http://localhost:$PORT/station/" || true; fi
exit 0
