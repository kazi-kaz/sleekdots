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
chmod +x "$HOME"/.local/bin/{barblur,barcolor,bar-size,pods-autoswitch,kash-lock,greeter-sync} 2>/dev/null || true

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
