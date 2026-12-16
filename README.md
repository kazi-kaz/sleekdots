# sleekdots

kash's Hyprland desktop on CachyOS: a matugen-themed Quickshell setup where the bar, menus, lock screen and login screen all follow the wallpaper.

## What's in here

| Part | Where | What it does |
|---|---|---|
| Bar | `.config/quickshell/bar/` | Quickshell bar (`shellbounce5.qml`): workspaces, clock with a cava visualizer, tray, volume, battery, wifi, bluetooth. Tint colour and opacity from `bar-color` / `bar-opacity`. |
| Tray menus | `.config/quickshell/bar/TrayMenu.qml` | Right-click menus for tray icons, drawn by the bar in its own style, with blur and a slide-down fade. |
| Power menu | `.config/quickshell/power/` | Slide-in power menu in the bar's style (Super+Ctrl+P). |
| Lock screen | `.config/hypr/hyprlock.conf` | hyprlock laid out like the login screen. |
| Lock fade | `.config/quickshell/lockfade/`, `.local/bin/kash-lock` | Click-through overlay that fades the desktop into the lock screen and back out on unlock. |
| Idle | `.config/hypr/hypridle.conf` | Dim, lock, screen off, suspend (Hyprland 0.57 Lua `hl.dsp.dpms` commands). |
| Login screen | `root/etc/greetd/` | greetd + Quickshell greeter (runs in `cage`): blurred wallpaper, clock, login pill, session switcher, power buttons. |
| Wallpaper sync | `.local/bin/greeter-sync`, `.config/systemd/user/kash-greeter-sync.*` | When matugen updates the colours, copies the wallpaper and colours to `/var/lib/kash-greeter` and renders the shared blurred `lock.png`. |
| Theming | `.config/matugen/`, `.config/gtk-3.0`, `.config/gtk-4.0`, `.config/kitty` | matugen templates and hooks; GTK CSS with blur-friendly transparency (Nautilus, file dialogs). |
| CovaFlow wallpaper | `.local/bin/covawall`, `.local/share/covawall/` | CovaFlow's Spicetify Liquid Coverflow as a live wallpaper. The wallpaper's `Spicetify` forwards to the real Spotify app through `covawall-bridge.js` (a Spicetify extension), so it sees every playlist and the full queue. `covawall on/off/toggle`. |
| Scripts | `.local/bin/` | `barcolor`, `bar-size`, `pods-autoswitch` (AirPods out → laptop speakers). |
| Terminal | `.config/fish`, `.config/fastfetch` | fish config, compact fastfetch with a PNG logo. |

Related projects, in their own repos: [sleekshot](https://github.com/kazi-kaz/sleekshot) (screenshots) and [sleekcopy](https://github.com/kazi-kaz/sleekcopy) (clipboard).

## Keeping the repo up to date

The repo mirrors the live files. After changing something on the laptop:

```fish
cd ~/sleekdots; ./sync.sh; git status
git add -A; git commit -m "sync"; git push
```

`sync.sh` skips files matugen generates (colours) and backups, and warns if anything looks like a password or token.

## Installing on a machine

```fish
./install.sh            # configs into ~ (existing files backed up to ~/.sleekdots-backup/)
./install.sh --greeter  # plus the greetd login screen (doesn't switch login managers for you)
```

Needs: Hyprland 0.57+ (Lua config), Quickshell 0.3+, hyprlock, hypridle, matugen, awww/waypaper, kitty, fish, cava, playerctl, brightnessctl, ImageMagick, rsync, JetBrainsMono Nerd Font, Fira Sans; for the greeter, greetd and cage; for covawall, python-gobject, webkitgtk-6.0, gtk4-layer-shell and Spicetify with CovaFlow's extension.

Some paths assume the user `kash` (`/home/kash/...`). Change them if your username is different.

### covawall setup

```fish
cp ~/.local/share/covawall/covawall-bridge.js ~/.config/spicetify/Extensions/
spicetify config extensions covawall-bridge.js; spicetify apply
covawall on
```

Settings in `~/.config/covawall/config.json`: `startview` (`albums`, `playlists`, `queue`, or empty to keep the last one) and `topoffset` (pixels left free for the bar).
