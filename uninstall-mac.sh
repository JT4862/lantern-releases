#!/bin/bash
# Take Lantern off a Mac (2026-12-10, JT: "a way to uninstall ... so we can run it again end to end").
# Stops Lantern's background services and moves everything the installer made into one folder in the
# Trash, so nothing is lost until you empty the Trash. No password needed: it's all in your home folder.
#
#   curl -fsSL https://raw.githubusercontent.com/JT4862/lantern-releases/main/uninstall-mac.sh | bash
#   ... | bash -s -- --yes          no question
#   ... | bash -s -- --keep-tools   leave ~/.local/node and ~/.local/python (if something else uses them)
#
# What goes: the Lantern app, ~/lantern (with your log and settings in ~/lantern/data), ~/lantern-previous,
# ~/lantern-updates, ~/lantern-models, ~/radio-node, ~/.config/lantern, ~/.config/radio-node,
# ~/Library/Logs/Lantern, ~/Library/LaunchAgents/cloud.lanternradio.*, and the Node and Python Lantern
# installed in ~/.local.
set -uo pipefail
YES=0; KEEP_TOOLS=0
for a in "$@"; do
  case "$a" in --yes|-y) YES=1 ;; --keep-tools) KEEP_TOOLS=1 ;; -h|--help) sed -n '2,14p' "$0"; exit 0 ;;
    *) echo "unknown option: $a" >&2; exit 2 ;; esac
done
[ "$(uname -s)" = Darwin ] || { echo "this is the Mac uninstaller" >&2; exit 1; }
[ "$(id -u)" != 0 ] || { echo "run it as yourself, not root" >&2; exit 1; }

items=(
  "/Applications/Lantern.app" "$HOME/Applications/Lantern.app"
  "$HOME/lantern" "$HOME/lantern-previous" "$HOME/lantern-updates" "$HOME/lantern-models" "$HOME/radio-node"
  "$HOME/.config/lantern" "$HOME/.config/radio-node" "$HOME/Library/Logs/Lantern"
)
[ "$KEEP_TOOLS" = 1 ] || items+=("$HOME/.local/node" "$HOME/.local/python")
for p in "$HOME"/Library/LaunchAgents/cloud.lanternradio.*.plist; do [ -e "$p" ] && items+=("$p"); done
found=(); for p in "${items[@]}"; do [ -e "$p" ] || [ -L "$p" ] && found+=("$p"); done
if [ ${#found[@]} -eq 0 ]; then echo "Lantern isn't on this Mac (nothing to take off)."; exit 0; fi

echo "This takes Lantern off this Mac. Into the Trash:"
for p in "${found[@]}"; do echo "  ${p/#$HOME/~}"; done
[ -d "$HOME/lantern/data" ] && echo "That includes your station's log and settings (~/lantern/data)."
if [ "$YES" = 0 ]; then
  if [ -r /dev/tty ]; then read -r -p "Go ahead? [y/N] " ok < /dev/tty || ok=""; else ok=""; fi
  case "$ok" in y|Y|yes|YES) ;; *) echo "Nothing changed."; exit 0 ;; esac
fi

# Stop the services first, so nothing is writing while it moves.
uid="$(id -u)"
osascript -e 'quit app "Lantern"' >/dev/null 2>&1 || true
for p in "$HOME"/Library/LaunchAgents/cloud.lanternradio.*.plist; do
  [ -e "$p" ] || continue
  label="$(basename "$p" .plist)"
  launchctl bootout "gui/$uid/$label" >/dev/null 2>&1 || launchctl bootout "user/$uid/$label" >/dev/null 2>&1 || true
done

bin="$HOME/.Trash/Lantern removed $(date +%Y-%m-%d\ %H.%M.%S)"
mkdir -p "$bin"
for p in "${found[@]}"; do
  rel="${p/#$HOME\//}"; rel="${rel#/}"
  mkdir -p "$bin/$(dirname "$rel")"
  mv "$p" "$bin/$rel" 2>/dev/null || echo "  couldn't move ${p/#$HOME/~} (in use, or not yours)"
done
echo "Done: Lantern is off this Mac. Everything is in the Trash, in \"$(basename "$bin")\"."
echo "To install it again: the installer from lanternradio.cloud."
