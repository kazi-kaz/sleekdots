#!/usr/bin/env python3
"""covawall: CovaFlow as a live wallpaper on Hyprland.

Shows the CovaFlow Wallpaper Engine build in a WebKitGTK view on the Wayland
"bottom" layer (above the normal wallpaper, below windows), and stands in for
Wallpaper Engine's JavaScript APIs:
  * settings (pairing code, start view, ...) come from ~/.config/covawall/config.json
  * now-playing changes come from Spotify over MPRIS (playerctl)
  * it pauses while a window is fullscreen (Hyprland events)
"""
import json, os, socket, subprocess, sys, threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("WebKit", "6.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Gtk4LayerShell as Layer, WebKit

URL = os.environ.get("COVAWALL_URL", "https://kazi-kaz.github.io/covaflow/wallpaper/")
CONF = os.path.expanduser("~/.config/covawall/config.json")
DATA = os.path.expanduser("~/.local/share/covawall")
CACHE = os.path.expanduser("~/.cache/covawall")
DEFAULTS = {
    "pairingcode": "",
    "startview": "queue",       # queue | albums | playlists
    "follow": True,             # drift back to what's playing when idle
    "showchrome": True,         # tabs and player bar
    "reflections": True,
    "topoffset": 60,            # room for the bar at the top
}

# Wallpaper Engine's media API, recreated so the page registers its listeners with us.
SHIM = """
(() => {
  const L = window.__covawall = { status: [], props: [], playback: [], timeline: [] };
  window.wallpaperRegisterMediaStatusListener     = f => L.status.push(f);
  window.wallpaperRegisterMediaPropertiesListener = f => L.props.push(f);
  window.wallpaperRegisterMediaPlaybackListener   = f => L.playback.push(f);
  window.wallpaperRegisterMediaTimelineListener   = f => L.timeline.push(f);
  L.emit = (kind, e) => (L[kind] || []).forEach(f => { try { f(e); } catch (err) { console.error(err); } });
})();
"""


def load_conf():
    conf = dict(DEFAULTS)
    try:
        with open(CONF) as f:
            conf.update(json.load(f))
    except FileNotFoundError:
        os.makedirs(os.path.dirname(CONF), exist_ok=True)
        with open(CONF, "w") as f:
            json.dump(DEFAULTS, f, indent=2)
    except Exception as e:
        print("covawall: bad config:", e, file=sys.stderr)
    return conf


class Wall:
    def __init__(self, app, monitor, session):
        self.ready = False
        win = Gtk.ApplicationWindow(application=app)
        Layer.init_for_window(win)
        Layer.set_namespace(win, "covawall")
        Layer.set_layer(win, Layer.Layer.BOTTOM)
        Layer.set_monitor(win, monitor)
        for edge in (Layer.Edge.TOP, Layer.Edge.BOTTOM, Layer.Edge.LEFT, Layer.Edge.RIGHT):
            Layer.set_anchor(win, edge, True)
        Layer.set_exclusive_zone(win, -1)
        Layer.set_keyboard_mode(win, Layer.KeyboardMode.NONE)

        view = WebKit.WebView(network_session=session)
        view.get_user_content_manager().add_script(WebKit.UserScript.new(
            SHIM, WebKit.UserContentInjectedFrames.TOP_FRAME,
            WebKit.UserScriptInjectionTime.START, None, None))
        s = view.get_settings()
        s.set_enable_developer_extras(bool(os.environ.get("COVAWALL_DEBUG")))
        view.connect("load-changed", self.on_load)
        view.load_uri(URL)
        win.set_child(view)
        win.present()
        self.win, self.view = win, view

    def js(self, code):
        self.view.evaluate_javascript(code, -1, None, None, None, None, None)

    def on_load(self, _view, event):
        if event == WebKit.LoadEvent.FINISHED:
            self.ready = True
            STATE.push_all(self)


class State:
    """What the page should know: settings, media, paused."""
    def __init__(self):
        self.walls = []
        self.conf = load_conf()
        self.media = None          # dict(title, artist, playing)
        self.media_ok = False
        self.paused = False

    def props_js(self):
        p = {k: {"value": v} for k, v in self.conf.items()}
        return f"window.wallpaperPropertyListener?.applyUserProperties({json.dumps(p)});"

    def push_all(self, wall):
        wall.js(self.props_js())
        wall.js(f"window.__covawall?.emit('status', {json.dumps({'enabled': self.media_ok})});")
        if self.media:
            self.push_media(wall)
        if self.paused:
            wall.js("window.wallpaperPropertyListener?.setPaused(true);")

    def push_media(self, wall):
        m = self.media
        wall.js(f"window.__covawall?.emit('props', {json.dumps({'title': m['title'], 'artist': m['artist']})});")
        state = 1 if m["playing"] else 2      # Wallpaper Engine: 1 playing, 2 paused
        wall.js(f"window.__covawall?.emit('playback', {json.dumps({'state': state})});")

    def each(self, fn):
        for w in self.walls:
            if w.ready:
                fn(w)

    # ---- updates (always called on the GTK main thread) ----
    def reload_conf(self):
        self.conf = load_conf()
        self.each(lambda w: w.js(self.props_js()))

    def set_media(self, title, artist, playing):
        self.media_ok = True
        self.media = {"title": title, "artist": artist, "playing": playing}
        self.each(self.push_media)

    def set_paused(self, paused):
        if paused == self.paused:
            return
        self.paused = paused
        self.each(lambda w: w.js(f"window.wallpaperPropertyListener?.setPaused({'true' if paused else 'false'});"))


STATE = State()


def watch_spotify():
    """Follow Spotify's MPRIS metadata/status with playerctl."""
    fmt = "{{status}}\t{{title}}\t{{artist}}"
    while True:
        try:
            p = subprocess.Popen(["playerctl", "-p", "spotify", "--follow", "metadata", "--format", fmt],
                                 stdout=subprocess.PIPE, text=True)
        except FileNotFoundError:
            print("covawall: playerctl not found; song changes will be slower", file=sys.stderr)
            return
        for line in p.stdout:
            parts = line.rstrip("\n").split("\t")
            if len(parts) == 3:
                status, title, artist = parts
                GLib.idle_add(STATE.set_media, title, artist, status == "Playing")
        p.wait()
        GLib.usleep(2_000_000)


def watch_hyprland():
    """Pause while anything is fullscreen (Hyprland socket2 'fullscreen>>1/0' events)."""
    sig = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")
    if not sig:
        return
    path = os.path.join(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "hypr", sig, ".socket2.sock")
    while True:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.connect(path)
                buf = b""
                while True:
                    chunk = s.recv(4096)
                    if not chunk:
                        break
                    buf += chunk
                    while b"\n" in buf:
                        line, buf = buf.split(b"\n", 1)
                        if line.startswith(b"fullscreen>>"):
                            GLib.idle_add(STATE.set_paused, line.endswith(b"1"))
        except OSError:
            pass
        GLib.usleep(3_000_000)


def main():
    os.makedirs(DATA, exist_ok=True)
    os.makedirs(CACHE, exist_ok=True)
    app = Gtk.Application(application_id="io.github.kazikaz.covawall")

    def activate(app):
        session = WebKit.NetworkSession.new(DATA, CACHE)   # keeps the Spotify login between runs
        monitors = Gdk.Display.get_default().get_monitors()
        for i in range(monitors.get_n_items()):
            STATE.walls.append(Wall(app, monitors.get_item(i), session))

        mon = Gio.File.new_for_path(CONF).monitor_file(Gio.FileMonitorFlags.NONE, None)
        mon.connect("changed", lambda *_: STATE.reload_conf())
        app._conf_monitor = mon

        threading.Thread(target=watch_spotify, daemon=True).start()
        threading.Thread(target=watch_hyprland, daemon=True).start()

    app.connect("activate", activate)
    app.run(None)


if __name__ == "__main__":
    main()
