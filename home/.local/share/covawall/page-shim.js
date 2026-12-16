/* Inside the wallpaper: a stand-in for window.Spicetify that forwards to the real
 * one in the Spotify app (through covawall and covawall-bridge). */
(() => {
  const WS_URL = "ws://127.0.0.1:47851/page";
  const st = { data: {}, queue: null, shuffle: false, duration: 0, playing: false, progress: 0, progressAt: 0, heart: false, locale: "" };
  const listeners = {};           // event name -> [fn]
  const pending = new Map();      // call id -> {resolve, reject}
  let ws = null, nextId = 1, ready = false;
  const onReady = [];

  const fire = (name, e) => (listeners[name] || []).forEach((f) => { try { f(e); } catch (x) { console.error(x); } });
  const addListener = (name, fn) => { (listeners[name] ||= []).push(fn); };

  function call(path, args) {
    return new Promise((resolve, reject) => {
      if (!ws || ws.readyState !== 1) return reject(new Error("Spotify isn't connected"));
      const id = nextId++;
      pending.set(id, { resolve, reject });
      ws.send(JSON.stringify({ type: "call", id, path, args }));
      setTimeout(() => { if (pending.has(id)) { pending.delete(id); reject(new Error(path + " timed out")); } }, 20000);
    });
  }

  // Values the extension reads synchronously, answered from the latest state.
  const SYNC = {
    "Player.data": () => st.data,
    "Queue": () => st.queue,
  };
  const SYNC_FN = {
    "Player.getShuffle": () => st.shuffle,
    "Player.getDuration": () => st.duration,
    "Player.isPlaying": () => st.playing,
    "Player.getProgress": () => st.playing ? st.progress + (Date.now() - st.progressAt) : st.progress,
    "Player.getHeart": () => st.heart,
    "Locale.getLocale": () => st.locale,
    "Player.addEventListener": (name, fn) => addListener(name, fn),
    "Player.removeEventListener": () => {},
    "Platform.PlayerAPI._events.addListener": (name, fn) => addListener(name, fn),
    "showNotification": (msg) => console.log("[spotify]", msg),
  };
  class Noop { constructor() {} register() {} deregister() {} }

  function node(path) {
    const target = function () {};
    return new Proxy(target, {
      get(_t, key) {
        if (key === "toJSON") return () => ({ __ref: path });
        if (typeof key === "symbol" || key === "then") return undefined;
        const p = path ? path + "." + key : key;
        if (p in SYNC) return SYNC[p]();
        return node(p);
      },
      apply(_t, _this, args) {
        if (path in SYNC_FN) return SYNC_FN[path](...args);
        return call(path, args);
      },
      construct() { return new Noop(); },   // Topbar.Button, ContextMenu.Item: nothing to add here
    });
  }
  window.Spicetify = node("");

  function connect() {
    ws = new WebSocket(WS_URL);
    ws.onopen = () => ws.send(JSON.stringify({ type: "hello", role: "page" }));
    ws.onmessage = (ev) => {
      let m; try { m = JSON.parse(ev.data); } catch { return; }
      if (m.type === "state") {
        Object.assign(st, m.state || {}, { progressAt: Date.now() });
        if (!ready) { ready = true; onReady.splice(0).forEach((f) => f()); }
      } else if (m.type === "progress") {
        Object.assign(st, { progress: m.progress, duration: m.duration, playing: m.playing, progressAt: Date.now() });
      } else if (m.type === "event") {
        fire(m.name);
      } else if (m.type === "result") {
        const p = pending.get(m.id); if (!p) return;
        pending.delete(m.id);
        m.ok ? p.resolve(m.value) : p.reject(new Error(m.error));
      } else if (m.type === "bridge") {
        document.documentElement.dataset.bridge = m.connected ? "on" : "off";
      }
    };
    ws.onclose = () => { pending.forEach((p) => p.reject(new Error("disconnected"))); pending.clear(); setTimeout(connect, 2000); };
  }
  window.__covawallReady = (fn) => (ready ? fn() : onReady.push(fn));
  connect();
})();
