#!/usr/bin/env bash
# install.sh: copy sleekdots onto this machine. Existing files are backed up first.
#   ./install.sh            configs in your home folder
#   ./install.sh --greeter  also the greetd login screen (asks for sudo; does NOT switch login managers)
set -euo pipefail
REPO="$(cd "$(dirname "$0")" && pwd)"
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP="$HOME/.sleekdots-backup/$STAMP"

echo "==> home configs (backups in $BACKUP)"
cd "$REPO/home"
find . -type f | while read -r f; do
  f="${f#./}"
  if [ -e "$HOME/$f" ]; then mkdir -p "$BACKUP/$(dirname "$f")"; cp -a "$HOME/$f" "$BACKUP/$f"; fi
  mkdir -p "$HOME/$(dirname "$f")"; cp -a "$f" "$HOME/$f"
done
chmod +x "$HOME"/.local/bin/{barcolor,bar-size,pods-autoswitch,kash-lock,greeter-sync,equicord-build} 2>/dev/null || true

echo "==> Equibop theme (Midnight + kash colours and dock)"
pkill -x equibop 2>/dev/null && sleep 1 || true   # Equibop rewrites its settings on exit
python3 - <<'PY'
import json, os
p = os.path.expanduser("~/.config/equibop/settings/settings.json")
os.makedirs(os.path.dirname(p), exist_ok=True)
s = json.load(open(p)) if os.path.exists(p) else {}
on = s.get("enabledThemes", [])
s["enabledThemes"] = [t for t in on if t not in ("midnight.theme.css", "kash.theme.css")] + ["midnight.theme.css", "kash.theme.css"]
json.dump(s, open(p, "w"), indent=4)
PY
# kash.theme.css comes from matugen; build it now from the current wallpaper if we can
wp=$(sed -n 's/^wallpaper = //p' "$HOME/.config/waypaper/config.ini" 2>/dev/null); wp="${wp/#\~/$HOME}"
if command -v matugen >/dev/null && [ -f "$wp" ]; then matugen image "$wp" --source-color-index 0 -m dark >/dev/null 2>&1 || true; fi

if [ "${1:-}" = "--greeter" ]; then
  echo "==> greetd login screen"
  sudo pacman -S --needed --noconfirm greetd cage imagemagick
  sudo install -Dm644 "$REPO/root/etc/greetd/kash-greeter/shell.qml" /etc/greetd/kash-greeter/shell.qml
  if [ -f "$REPO/root/etc/greetd/config.toml" ]; then
    [ -f /etc/greetd/config.toml ] && sudo cp -n /etc/greetd/config.toml /etc/greetd/config.toml.orig
    sudo install -Dm644 "$REPO/root/etc/greetd/config.toml" /etc/greetd/config.toml
  fi
  sudo install -d -m755 -o "$(id -un)" -g "$(id -gn)" /var/lib/kash-greeter
  [ -e /var/lib/kash-greeter/last-session ] || sudo install -m644 -o greeter -g greeter /dev/null /var/lib/kash-greeter/last-session
  systemctl --user daemon-reload
  systemctl --user enable --now kash-greeter-sync.path
  "$HOME/.local/bin/greeter-sync" || true
  echo
  echo "Greeter installed. To switch to it (from Plasma Login Manager):"
  echo "  sudo systemctl disable plasmalogin.service; sudo systemctl enable greetd.service; reboot"
  echo "To switch back (e.g. from Ctrl+Alt+F3):"
  echo "  sudo systemctl disable greetd.service; sudo systemctl enable plasmalogin.service; reboot"
fi

echo
echo "Done. Log out and back in to load everything."
