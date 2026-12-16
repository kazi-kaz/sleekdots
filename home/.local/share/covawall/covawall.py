#!/usr/bin/env python3
"""covawall: CovaFlow (the Spicetify Liquid Coverflow) as a live wallpaper on Hyprland.

The wallpaper runs the same liquid-coverflow.js that Spicetify installs in Spotify,
but in a WebKitGTK view on the Wayland "bottom" layer (above the normal wallpaper,
below windows). Its window.Spicetify is a stand-in that forwards every call to the
real Spotify app through covawall-bridge (a small Spicetify extension), so the
wallpaper sees exactly what Spotify sees: every playlist, the full queue.

    wallpaper page  <->  ws://127.0.0.1:47851 (this program)  <->  covawall-bridge in Spotify
"""
import asyncio, base64, hashlib, json, os, struct, sys, threading

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
gi.require_version("WebKit", "6.0")
gi.require_version("Gtk4LayerShell", "1.0")
from gi.repository import Gdk, Gio, GLib, Gtk, Gtk4LayerShell as Layer, WebKit

PORT = 47851
ORIGIN = f"http://127.0.0.1:{PORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
CONF = os.path.expanduser("~/.config/covawall/config.json")
DATA = os.path.expanduser("~/.local/share/covawall/web")
CACHE = os.path.expanduser("~/.cache/covawall")
EXT_PATHS = [  # the installed Spicetify extension first, so it always matches Spotify's copy
    os.path.expanduser("~/.config/spicetify/Extensions/liquid-coverflow.js"),
    os.path.join(HERE, "liquid-coverflow.js"),
]
DEFAULTS = {"startview": "", "topoffset": 48}   # startview: "", "albums", "playlists" or "queue"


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


def build_page(conf):
    src = next((open(p).read() for p in EXT_PATHS if os.path.exists(p)), None)
    if src is None:
        return "<body style='background:#111;color:#ccc;font:16px sans-serif;display:grid;place-items:center;height:100vh;margin:0'>" \
               "liquid-coverflow.js not found. Install CovaFlow's Spicetify extension first.</body>"
    shim = open(os.path.join(HERE, "page-shim.js")).read()
    return f"""<!doctype html><html><head><meta charset="utf-8">
<style>html,body{{margin:0;height:100%;overflow:hidden;background:#121212}}
#cw-wait{{position:fixed;inset:0;display:grid;place-items:center;color:#aaa;font:15px sans-serif}}</style>
<script>{shim}</script></head><body><div id="cw-wait">Waiting for Spotify…</div>
<script>
const SRC = {json.dumps(src)};
const START = {json.dumps(conf.get("startview") or "")};
window.__covawallReady(() => {{
  try {{
    const k = "liquid-coverflow:v1", s = JSON.parse(localStorage.getItem(k) || "{{}}");
    if (START) s.source = START;
    localStorage.setItem(k, JSON.stringify(s));
  }} catch (e) {{}}
  document.getElementById("cw-wait")?.remove();
  (0, eval)(SRC);
  // It's a wallpaper: if it gets closed, open it again.
  const keep = () => {{ if (!document.body.classList.contains("lcf-is-open")) window.LiquidCoverflow?.open(); }};
  setTimeout(keep, 300);
  new MutationObserver(() => setTimeout(keep, 500)).observe(document.body, {{ attributes: true, attributeFilter: ["class"] }});
}});
</script></body></html>"""


# ------------------------------------------------------------------ relay
class Relay:
    """A tiny WebSocket server: pages <-> bridge."""
    def __init__(self):
        self.bridge = None
        self.pages = {}
        self.next_page = 1
        self.last_state = None

    async def handle(self, reader, writer):
        try:
            head = await reader.readuntil(b"\r\n\r\n")
        except Exception:
            writer.close(); return
        lines = head.decode(errors="replace").split("\r\n")
        path = lines[0].split(" ")[1] if len(lines[0].split(" ")) > 1 else "/"
        hdr = {k.strip().lower(): v.strip() for k, _, v in (l.partition(":") for l in lines[1:] if ":" in l)}
        key, origin = hdr.get("sec-websocket-key"), hdr.get("origin", "")
        role = "bridge" if path.startswith("/bridge") else "page" if path.startswith("/page") else None
        # only Spotify may be the bridge, only our own wallpaper page may be a page
        allowed = (role == "bridge" and "spotify" in origin) or (role == "page" and origin == ORIGIN)
        if not key and role is None and path.split("?")[0] == "/":
            body = build_page(load_conf()).encode()
            writer.write(b"HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
                         + f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
            await writer.drain(); writer.close(); return
        if not key or not allowed:
            writer.write(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\n\r\n"); await writer.drain(); writer.close(); return
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        writer.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                      f"Sec-WebSocket-Accept: {accept}\r\n\r\n").encode())
        await writer.drain()

        pid = None
        if role == "bridge":
            if self.bridge: self.bridge.close()
            self.bridge = writer
            await self.broadcast({"type": "bridge", "connected": True})
        else:
            pid = self.next_page; self.next_page += 1
            self.pages[pid] = writer
            await self.send(writer, {"type": "bridge", "connected": self.bridge is not None})
            if self.last_state: await self.send(writer, self.last_state)
        try:
            while True:
                msg = await self.recv(reader, writer)
                if msg is None: break
                try: m = json.loads(msg)
                except ValueError: continue
                if role == "bridge": await self.from_bridge(m)
                else: await self.from_page(pid, writer, m)
        except (asyncio.IncompleteReadError, ConnectionError):
            pass
        finally:
            if role == "bridge" and self.bridge is writer:
                self.bridge = None
                await self.broadcast({"type": "bridge", "connected": False})
            if pid: self.pages.pop(pid, None)
            writer.close()

    async def from_page(self, pid, writer, m):
        if m.get("type") == "hello":
            if self.bridge: await self.send(self.bridge, {"type": "hello"})
        elif m.get("type") == "call":
            if not self.bridge:
                await self.send(writer, {"type": "result", "id": m.get("id"), "ok": False, "error": "Spotify isn't running"})
            else:
                m["page"] = pid
                await self.send(self.bridge, m)

    async def from_bridge(self, m):
        t = m.get("type")
        if t == "result":
            w = self.pages.get(m.get("page"))
            if w: await self.send(w, m)
        elif t in ("state", "event", "progress"):
            if t == "state": self.last_state = m
            await self.broadcast(m)

    async def broadcast(self, m):
        for w in list(self.pages.values()):
            await self.send(w, m)

    @staticmethod
    async def send(writer, obj):
        data = json.dumps(obj).encode()
        n = len(data)
        head = bytes([0x81, n]) if n < 126 else bytes([0x81, 126]) + struct.pack(">H", n) if n < 65536 \
            else bytes([0x81, 127]) + struct.pack(">Q", n)
        try:
            writer.write(head + data); await writer.drain()
        except ConnectionError:
            pass

    @staticmethod
    async def recv(reader, writer):
        parts = []
        while True:
            b0, b1 = await reader.readexactly(2)
            op, n = b0 & 0x0F, b1 & 0x7F
            if n == 126: n = struct.unpack(">H", await reader.readexactly(2))[0]
            elif n == 127: n = struct.unpack(">Q", await reader.readexactly(8))[0]
            mask = await reader.readexactly(4) if b1 & 0x80 else b"\0\0\0\0"
            data = bytearray(await reader.readexactly(n))
            for i in range(n): data[i] ^= mask[i % 4]
            if op == 8: return None                       # close
            if op == 9:                                   # ping -> pong
                writer.write(bytes([0x8A, len(data)]) + data); continue
            if op in (0, 1, 2): parts.append(bytes(data))
            if b0 & 0x80: return b"".join(parts).decode(errors="replace")


def run_relay():
    loop = asyncio.new_event_loop()
    asyncio.set_event_loop(loop)
    relay = Relay()
    server = loop.run_until_complete(asyncio.start_server(relay.handle, "127.0.0.1", PORT))
    loop.run_until_complete(server.serve_forever())


# ------------------------------------------------------------------ windows
class Wall:
    def __init__(self, app, monitor, session, conf):
        win = Gtk.ApplicationWindow(application=app)
        Layer.init_for_window(win)
        Layer.set_namespace(win, "covawall")
        Layer.set_layer(win, Layer.Layer.BOTTOM)
        Layer.set_monitor(win, monitor)
        for edge in (Layer.Edge.TOP, Layer.Edge.BOTTOM, Layer.Edge.LEFT, Layer.Edge.RIGHT):
            Layer.set_anchor(win, edge, True)
        Layer.set_exclusive_zone(win, -1)
        Layer.set_keyboard_mode(win, Layer.KeyboardMode.NONE)
        self.win = win
        self.view = WebKit.WebView(network_session=session)
        self.view.get_settings().set_enable_developer_extras(bool(os.environ.get("COVAWALL_DEBUG")))
        win.set_child(self.view)
        self.apply(conf)
        win.present()

    def apply(self, conf):
        Layer.set_margin(self.win, Layer.Edge.TOP, int(conf.get("topoffset") or 0))
        self.view.load_uri(ORIGIN + "/")       # served by the relay below


def main():
    for d in (DATA, CACHE): os.makedirs(d, exist_ok=True)
    threading.Thread(target=run_relay, daemon=True).start()
    app = Gtk.Application(application_id="io.github.kazikaz.covawall")
    walls = []

    def activate(app):
        conf = load_conf()
        session = WebKit.NetworkSession.new(DATA, CACHE)
        monitors = Gdk.Display.get_default().get_monitors()
        for i in range(monitors.get_n_items()):
            walls.append(Wall(app, monitors.get_item(i), session, conf))
        mon = Gio.File.new_for_path(CONF).monitor_file(Gio.FileMonitorFlags.NONE, None)
        def changed(_m, _f, _o, ev):
            if ev == Gio.FileMonitorEvent.CHANGES_DONE_HINT:
                c = load_conf()
                for w in walls: w.apply(c)
        mon.connect("changed", changed)
        app._mon = mon

    app.connect("activate", activate)
    app.run(None)


if __name__ == "__main__":
    main()
