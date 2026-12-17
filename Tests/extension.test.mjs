// Runs Extention/background.js and content.js against a fake Chrome and page. node Tests/extension.test.mjs
import fs from "node:fs";
import vm from "node:vm";
const ev = () => { const f = []; return { addListener: (x) => f.push(x), fire: (...a) => f.map((x) => x(...a)) }; };
const read = (f) => fs.readFileSync(new URL(`../Extention/${f}`, import.meta.url), "utf8");
const tick = () => new Promise((r) => setTimeout(r, 5));
let bad = 0;
const check = (n, ok) => { console.log(ok ? "PASS" : "FAIL", n); if (!ok) bad = 1; };

// Background
const fromTab = ev(), removed = ev(), native = ev(), toTabs = [];
let shown;
const nativeOut = [];
const chrome = {
  runtime: { onMessage: fromTab, connectNative: () => ({ onMessage: native, onDisconnect: ev(), postMessage: (m) => { nativeOut.push(m); if ("track" in m) shown = m.track; } }),
    onStartup: ev(), onInstalled: ev() },
  windows: { update: async (id, o) => toTabs.push(['window', id, o.focused]) },
  tabs: { onRemoved: removed, update: async (id, o) => (toTabs.push(['tab', id, o.active]), { windowId: 9 }), sendMessage: async (id, m, o) => toTabs.push([id, o.frameId, m.cmd]) },
  alarms: { create() {}, onAlarm: ev() },
};
vm.runInNewContext(read("background.js"), { chrome, Date, Map, JSON, Uint8Array, btoa, String, Number,
  setTimeout, clearTimeout, fetch: async () => ({ arrayBuffer: async () => new Uint8Array([1, 2]).buffer }) });
const say = async (tab, title, playing) => { fromTab.fire({ state: title && { title, artist: "", art: "", playing, duration: 100, elapsed: 0, rate: 1, timestamp: 0 } }, { tab: { id: tab }, frameId: 0 }); await tick(); await tick(); };
await say(1, "YouTube", true);
check("shows YouTube", shown?.title === "YouTube" && shown.playing === 1);
await new Promise((r) => setTimeout(r, 3));
await say(2, "Facebook", true);
check("newer tab wins", shown?.title === "Facebook");
await say(2, "Facebook", false);
check("back to YouTube when Facebook stops", shown?.title === "YouTube");
await say(2, "Facebook", true); removed.fire(2); await tick(); await tick();
check("back to YouTube when Facebook's tab closes", shown?.title === "YouTube");
await say(1, "YouTube", false);
check("a paused tab still shows when nothing plays", shown?.title === "YouTube" && shown.playing === 0);
await say(3, "Silent page", false);
check("tabs that never played are ignored", shown?.title === "YouTube");
native.fire({ cmd: "toggle", key: "1:0" }); await tick();
check("commands reach the tab", toTabs.at(-1)?.join() === "1,0,toggle");
native.fire({ cmd: "reveal", key: "1:0" }); await tick(); await tick();
check("reveal brings up the tab and its window", toTabs.slice(-2).join() === "tab,1,true,window,9,true");
await say(1, null); check("leaving the page clears it", shown === null);

// Focus mode
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const timers = [];
toTabs.length = 0;
native.fire({ cmd: "focus", on: true });
await say(1, "YouTube", true); await wait(3);
await say(2, "Facebook", true); await wait(1100);
check("focus pauses the older tab", toTabs.some((x) => x.join() === "1,0,pause") && !toTabs.some((x) => x[0] === 2));
await say(1, "YouTube", false);
await say(2, "Facebook", false); await wait(1100);
check("it resumes when nothing else plays", toTabs.at(-1)?.join() === "1,0,play");
await say(1, "YouTube", true);
await say(3, "Notification", true); await say(3, "Notification", false); await wait(1100);
check("a short sound changes nothing", toTabs.at(-1)?.join() === "1,0,play");
toTabs.length = 0;
await say(4, "Podcast", true); await wait(3);
await say(1, "YouTube", false); await wait(1100);
await say(4, "Podcast", false); await wait(1100);
check("a tab you paused yourself stays paused", !toTabs.some((x) => x.join() === "1,0,play"));
native.fire({ cmd: "focus", on: false });
await say(5, "Radio", true); await wait(1100);
check("off: tabs play together", !toTabs.some((x) => x[2] === "pause"));

// Content script on a fake page
const listeners = {}, sent = [];
let captionTick = null;
class HTMLMediaElement { constructor(o) { Object.assign(this, { paused: true, ended: false, muted: false, volume: 1, duration: 120, currentTime: 0, playbackRate: 1 }, o); }
  play() { this.paused = false; fire("playing", this); return Promise.resolve(); } pause() { this.paused = true; fire("pause", this); } }
const fire = (t, target) => (listeners[t] || []).forEach((f) => f({ type: t, target, source: target, data: target }));
const pageMsgs = ev();
let lines = [];
vm.runInNewContext(read("content.js"), {
  HTMLMediaElement, document: { title: "Tab title", querySelectorAll: (q) => q === ".caption-visual-line" ? lines.map((t) => ({ textContent: t })) : [] }, location: { hostname: "www.youtube.com" }, window: {}, Number, JSON, Math, Date,
  addEventListener: (t, f) => { (listeners[t] ||= []).push(f); }, setInterval: (f, ms) => { if (ms === 250) captionTick = f; return 1; }, clearInterval() {},
  chrome: { runtime: { sendMessage: (m) => sent.push(m), onMessage: pageMsgs } },
});
const muted = new HTMLMediaElement({ muted: true }), video = new HTMLMediaElement();
muted.paused = false; fire("playing", muted);
check("muted autoplay is ignored", sent.length === 0);
video.play();
check("reports the heard video", sent.at(-1)?.state?.playing === true && sent.at(-1).state.title === "Tab title" && sent.at(-1).state.artist === "youtube.com");
pageMsgs.fire({ cmd: "toggle" });
check("toggle pauses it", video.paused && sent.at(-1).state.playing === false);
pageMsgs.fire({ cmd: "play" });
check("play resumes it", !video.paused);
lines = [" And that is how ", "we learn English"]; captionTick?.();
check("reads YouTube captions while playing", sent.at(-1).state.caption === "And that is how\nwe learn English");
lines = []; captionTick?.();
pageMsgs.fire({ cmd: "seek", t: 42 });
check("no captions shown, none sent", sent.at(-1).state.caption === "");
check("seek moves it", video.currentTime === 42);
check("reports whether CC is on", sent.at(-1).state.cc === false);

// page.js keeps YouTube's captions track
const posted = [];
class FakeXHR { open() {} send() { this.responseText = JSON.stringify({ events: [{ tStartMs: 1000, dDurationMs: 2000, segs: [{ utf8: "Hello " }, { utf8: "world" }] }, { tStartMs: 3000, dDurationMs: 500 }] }); (this.l || (() => {}))(); } addEventListener(t, f) { this.l = f; } }
const pageWin = { fetch: async () => ({ clone: () => ({ text: async () => "{}" }) }), postMessage: (m) => posted.push(m) };
vm.runInNewContext(read("page.js"), { window: pageWin, XMLHttpRequest: FakeXHR, location: { hostname: "www.youtube.com" }, navigator: {}, JSON, addEventListener() {}, setInterval() {}, clearInterval() {} });
const x = new FakeXHR(); x.open("GET", "https://www.youtube.com/api/timedtext?v=1&fmt=json3"); x.send();
check("captures the captions track", JSON.stringify(posted.at(-1)?.notchCues) === JSON.stringify([[1000, 3000, "Hello world"]]));
x.send = function () { this.responseText = JSON.stringify({ events: [{ tStartMs: 0, dDurationMs: 900, segs: [{ utf8: "we" }, { utf8: " learn", tOffsetMs: 400 }] }] }); this.l(); };
x.open("GET", "https://www.youtube.com/api/timedtext?kind=asr"); x.send();
check("keeps word timing of auto captions", JSON.stringify(posted.at(-1)?.notchCues) === JSON.stringify([[0, 900, "we learn", [[0, "we"], [400, " learn"]]]]));
const other = { window: { fetch: pageWin.fetch, postMessage() {} }, XMLHttpRequest: class {}, location: { hostname: "example.com" }, navigator: {}, JSON, addEventListener() {}, setInterval() {}, clearInterval() {} };
const before = other.window.fetch;
vm.runInNewContext(read("page.js"), other);
check("leaves other sites alone", other.window.fetch === before);

// background forwards the track for the shown tab
await say(8, "Lesson", true);
fromTab.fire({ cues: [[0, 1000, "Hi"]] }, { tab: { id: 8 }, frameId: 0 }); await tick(); await tick();
check("sends the captions track of the shown tab", nativeOut.some((m) => m.cues?.key === "8:0" && m.cues.list.length === 1));
process.exit(bad);
