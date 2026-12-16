/*
 * covawall-bridge: lets the CovaFlow wallpaper (covawall) use this Spotify app.
 * Runs inside Spotify as a Spicetify extension and connects to covawall on
 * ws://127.0.0.1:47851. It answers the wallpaper's calls with the real Spicetify
 * APIs, so the wallpaper sees everything this app sees (any playlist, full queue).
 */
(function covawallBridge() {
  "use strict";
  const S = window.Spicetify;
  if (!S || !S.Player || !S.Platform) { setTimeout(covawallBridge, 500); return; }
  if (window.__covawallBridge) return;
  window.__covawallBridge = true;

  const URL = "ws://127.0.0.1:47851/bridge";
  let ws = null;

  // Make values JSON-safe (drop functions and cycles).
  function plain(v) {
    const seen = new WeakSet();
    try {
      return JSON.parse(JSON.stringify(v, (k, x) => {
        if (typeof x === "function") return undefined;
        if (typeof x === "bigint") return Number(x);
        if (x && typeof x === "object") { if (seen.has(x)) return undefined; seen.add(x); }
        return x;
      }));
    } catch { return null; }
  }
  const resolve = (path) => path.split(".").reduce((o, k) => (o == null ? o : o[k]), S);
  // {__ref: "GraphQL.Definitions.getAlbum"} -> the real object
  const revive = (a) => {
    if (a && typeof a === "object") {
      if (typeof a.__ref === "string") return resolve(a.__ref);
      if (Array.isArray(a)) return a.map(revive);
      const o = {};
      for (const k in a) o[k] = revive(a[k]);
      return o;
    }
    return a;
  };

  function snapshot() {
    const P = S.Player;
    const safe = (f, d) => { try { return f(); } catch { return d; } };
    return plain({
      data: P.data,
      queue: S.Queue,
      shuffle: safe(() => P.getShuffle(), false),
      duration: safe(() => P.getDuration(), 0),
      playing: safe(() => P.isPlaying(), false),
      progress: safe(() => P.getProgress(), 0),
      heart: safe(() => P.getHeart(), false),
      locale: safe(() => S.Locale.getLocale(), ""),
    });
  }
  const send = (m) => { if (ws && ws.readyState === 1) ws.send(JSON.stringify(m)); };
  const pushState = () => send({ type: "state", state: snapshot() });

  async function onMessage(ev) {
    let m;
    try { m = JSON.parse(ev.data); } catch { return; }
    if (m.type === "hello") { pushState(); return; }
    if (m.type !== "call") return;
    const parts = m.path.split(".");
    const name = parts.pop();
    const self = parts.length ? resolve(parts.join(".")) : S;
    try {
      const fn = self?.[name];
      if (typeof fn !== "function") throw new Error(`${m.path} is not available`);
      const result = await fn.apply(self, revive(m.args || []));
      send({ type: "result", id: m.id, page: m.page, ok: true, value: plain(result) });
    } catch (e) {
      send({ type: "result", id: m.id, page: m.page, ok: false, error: String(e?.message || e) });
    }
    // anything that changes playback: send fresh state right away
    if (/^Player\.|PlayerAPI|addToQueue/.test(m.path)) setTimeout(pushState, 250);
  }

  function connect() {
    try { ws = new WebSocket(URL); } catch { setTimeout(connect, 3000); return; }
    ws.onopen = () => { send({ type: "hello", role: "bridge" }); pushState(); };
    ws.onmessage = onMessage;
    ws.onclose = () => { ws = null; setTimeout(connect, 3000); };
    ws.onerror = () => { try { ws.close(); } catch {} };
  }

  const event = (name) => { pushState(); send({ type: "event", name }); };
  S.Player.addEventListener?.("songchange", () => event("songchange"));
  S.Player.addEventListener?.("onplaypause", () => event("onplaypause"));
  try { S.Platform.PlayerAPI?._events?.addListener?.("queue_update", () => event("queue_update")); } catch {}
  // keep the progress bar honest
  setInterval(() => {
    const P = S.Player;
    try { send({ type: "progress", progress: P.getProgress(), duration: P.getDuration(), playing: P.isPlaying() }); } catch {}
  }, 1000);

  connect();
})();
