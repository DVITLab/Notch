// Watches the page's audio and video and reports the one that is heard. Never reads page content.
let media = null;
let meta = { title: "", artist: "", art: "" };
let last = "";
let timer = 0;
let caption = "";
let captionTimer = 0;

// YouTube draws the captions you turned on (CC) into the player; read the lines shown right now.
const youtube = /(^|\.)youtube\.com$/.test(location.hostname);
function readCaption() {
  // With the captions track Notch follows the video itself: just watch for CC being turned on or off.
  if (cues.length) { caption = ""; if (media) report(); return; }
  let lines = [...document.querySelectorAll(".caption-visual-line")].map((l) => l.textContent.trim());
  if (!lines.length) lines = [...document.querySelectorAll(".ytp-caption-segment")].map((l) => l.textContent.trim());
  const text = lines.filter(Boolean).join("\n");
  if (text === caption) return;
  caption = text;
  if (media) report(true);
}
// Whether CC is turned on in the YouTube player.
const ccOn = () => document.querySelector?.(".ytp-subtitles-button")?.getAttribute("aria-pressed") === "true";
let cues = [];
function sendCues() { try { chrome.runtime.sendMessage({ cues }); } catch {} }

function watchCaptions() {
  clearInterval(captionTimer);
  captionTimer = youtube && media && !media.paused ? setInterval(readCaption, cues.length ? 1000 : 250) : 0;
  if (!captionTimer && caption) { caption = ""; }
}

const heard = (m) => !m.muted && m.volume > 0;

function report(force) {
  const m = media;
  const s = m && {
    playing: !m.paused && !m.ended && heard(m),
    title: meta.title || document.title || location.hostname,
    artist: meta.artist || location.hostname.replace(/^www\./, ""),
    art: meta.art,
    duration: Number.isFinite(m.duration) ? m.duration : 0,
    elapsed: m.currentTime,
    rate: m.playbackRate,
    caption,
    cc: youtube && ccOn(),
  };
  // Position is sent only when it jumps; the app moves the clock forward itself.
  const key = JSON.stringify(s && { ...s, elapsed: Math.round(s.elapsed / 3) });
  if (!force && key === last) return;
  last = key;
  try { chrome.runtime.sendMessage({ state: s && { ...s, timestamp: Date.now() / 1000 } }); } catch { /* extension reloaded */ }
}

function changed(e) {
  const m = e.target;
  if (!(m instanceof HTMLMediaElement)) return;
  // A new video: its captions track, if any, arrives again.
  if (e.type === "emptied" && cues.length) { cues = []; sendCues(); watchCaptions(); }
  if (!m.paused && heard(m)) media = m;
  // Muted autoplay and other silent players are not ours to show.
  if (m !== media) return;
  report(e.type === "seeked");
  clearInterval(timer);
  timer = media && !media.paused ? setInterval(() => report(true), 10000) : 0;
  watchCaptions();
}
for (const t of ["playing", "pause", "ended", "seeked", "ratechange", "volumechange", "durationchange", "emptied"]) {
  addEventListener(t, changed, true);
}
addEventListener("message", (e) => {
  if (e.source !== window) return;
  if (e.data?.notchCues) { cues = e.data.notchCues; sendCues(); watchCaptions(); return; }
  if (!e.data?.notchMeta) return;
  meta = e.data.notchMeta;
  if (media) report();
});
addEventListener("pagehide", () => { if (media) try { chrome.runtime.sendMessage({ state: null }); } catch {} });

chrome.runtime.onMessage.addListener((m) => {
  if (!media) return;
  if (m.cmd === "play") media.play().catch(() => {});
  else if (m.cmd === "pause") media.pause();
  else if (m.cmd === "toggle") media.paused ? media.play().catch(() => {}) : media.pause();
  else if (m.cmd === "seek") media.currentTime = Math.max(0, m.t);
});
