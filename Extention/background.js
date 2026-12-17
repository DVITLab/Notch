// Keeps every tab that has played sound, and tells Notch which one to show:
// the one that started playing most recently, or, when none is playing, the last one that did.
const HOST = "local.notch";
let port = null;
const players = new Map(); // "tabId:frameId" -> state with .started
const art = new Map();     // artwork URL -> base64
// Focus mode: one tab plays at a time. Tabs paused by it resume, newest first, once nothing plays.
let focus = false;
const held = new Set();    // keys paused by focus mode
let focusTimer = 0;
let sent = "";
const cueStore = new Map(); // key -> captions track [startMs, endMs, text]
let cuesSentFor = null;

function connect() {
  if (port) return;
  const p = chrome.runtime.connectNative(HOST);
  port = p;
  sent = "";
  cuesSentFor = null;
  p.onMessage.addListener(command);
  p.onDisconnect.addListener(() => {
    void chrome.runtime.lastError; // Notch is not running; the alarm retries
    if (port === p) port = null;
  });
  push();
}

function current() {
  let best = null;
  for (const [key, s] of players) {
    const better = !best || (s.playing && !best.s.playing) || (s.playing === best.s.playing && s.started > best.s.started);
    if (better) best = { key, s };
  }
  return best;
}

async function artwork(url) {
  if (!url || art.has(url)) return art.get(url) || "";
  art.set(url, "");
  try {
    const bytes = new Uint8Array(await (await fetch(url)).arrayBuffer());
    if (bytes.length > 2e6) return "";
    let bin = "";
    for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    if (art.size > 30) art.delete(art.keys().next().value);
    art.set(url, btoa(bin));
    push();
  } catch { art.delete(url); }
  return "";
}

async function push() {
  const c = current();
  const msg = c ? { track: { key: c.key, bundle: "chrome-tab", title: c.s.title, artist: c.s.artist,
    playing: c.s.playing ? 1 : 0, duration: c.s.duration, elapsed: c.s.elapsed, rate: c.s.rate,
    timestamp: c.s.timestamp, canNext: 0, canPrev: 0, caption: c.s.caption || "", cc: c.s.cc ? 1 : 0, artwork: await artwork(c.s.art) } } : { track: null };
  // The captions track goes once per tab change, not with every update.
  const key = c?.key ?? null, list = (key && cueStore.get(key)) || [];
  if (cuesSentFor !== key + ":" + list.length) {
    cuesSentFor = key + ":" + list.length;
    try { port?.postMessage({ cues: { key, list } }); } catch { port = null; }
  }
  const s = JSON.stringify(msg);
  if (s === sent) return;
  sent = s;
  try { port?.postMessage(msg); } catch { port = null; }
}

function tell(key, cmd) {
  const [tab, frame] = key.split(":").map(Number);
  chrome.tabs.sendMessage(tab, { cmd }, { frameId: frame }).catch(() => {});
}

// Waits a moment, so a short sound or a page moving to its next video doesn't reshuffle tabs.
function settle() {
  clearTimeout(focusTimer);
  focusTimer = setTimeout(() => {
    if (!focus) return;
    const playing = [...players].filter(([, s]) => s.playing).sort((a, b) => b[1].started - a[1].started);
    for (const [key] of playing.slice(1)) { held.add(key); tell(key, "pause"); }
    if (playing.length) { held.delete(playing[0][0]); return; }
    const next = [...held].filter((k) => players.has(k)).sort((a, b) => players.get(b).started - players.get(a).started)[0];
    if (next) { held.delete(next); tell(next, "play"); }
  }, 1000);
}

function update(key, s) {
  const was = players.get(key);
  if (!s) held.delete(key);
  if (!s) { players.delete(key); cueStore.delete(key); }
  else if (s.playing || was) players.set(key, { ...s, started: s.playing && !was?.playing ? Date.now() : was?.started || 0 });
  connect();
  push();
  if (focus && (!s || s.playing !== was?.playing)) settle();
}

chrome.runtime.onMessage.addListener((m, sender) => {
  if (sender.tab && "cues" in m) {
    const key = `${sender.tab.id}:${sender.frameId}`;
    if (m.cues.length) cueStore.set(key, m.cues); else cueStore.delete(key);
    return void push();
  }
  if (sender.tab && "state" in m) update(`${sender.tab.id}:${sender.frameId}`, m.state);
});
chrome.tabs.onRemoved.addListener((id) => {
  for (const key of [...players.keys()]) if (key.startsWith(id + ":")) { players.delete(key); held.delete(key); cueStore.delete(key); }
  push();
  if (focus) settle();
});

async function reveal(key) {
  const tab = await chrome.tabs.update(Number(key.split(":")[0]), { active: true }).catch(() => null);
  if (tab) await chrome.windows.update(tab.windowId, { focused: true }).catch(() => {});
}

function command({ cmd, key, t, on }) {
  if (cmd === "focus") {
    focus = !!on;
    if (focus) settle(); else held.clear();
    return;
  }
  if (!players.has(key)) return;
  if (cmd === "reveal") return reveal(key);
  const [tab, frame] = key.split(":").map(Number);
  chrome.tabs.sendMessage(tab, { cmd, t }, { frameId: frame }).catch(() => {});
}

chrome.alarms.create("reconnect", { periodInMinutes: 0.5 });
chrome.alarms.onAlarm.addListener(connect);
chrome.runtime.onStartup.addListener(connect);
chrome.runtime.onInstalled.addListener(connect);
connect();
