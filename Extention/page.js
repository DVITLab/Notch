// Runs in the page itself, only to read the title and artwork the site gives the system media controls.
(() => {
  let last = "", timer = 0;
  function send() {
    const m = navigator.mediaSession?.metadata;
    const art = m?.artwork?.length ? [...m.artwork].sort((a, b) => parseInt(b.sizes) - parseInt(a.sizes))[0].src : "";
    const info = { title: m?.title || "", artist: m?.artist || "", art };
    const s = JSON.stringify(info);
    if (s !== last) { last = s; window.postMessage({ notchMeta: info }, "*"); }
  }
  // Check only while something plays; sites update the metadata when the track changes.
  // YouTube downloads the whole captions track (with timing) when you turn CC on; keep a copy for Notch,
  // which can then follow the video even while the page is hidden and stops drawing captions.
  if (/(^|\.)youtube\.com$/.test(location.hostname)) {
    const isTrack = (u) => typeof u === "string" && u.includes("/api/timedtext");
    const take = (text) => {
      try {
        const cues = (JSON.parse(text).events || []).filter((e) => e.segs).map((e) => {
          const start = e.tStartMs || 0;
          const cue = [start, start + (e.dDurationMs || 0), e.segs.map((s) => s.utf8 || "").join("").trim()];
          // Auto-generated captions time every word; keep that so Notch can show each word as it is said.
          if (e.segs.some((s) => s.tOffsetMs)) cue.push(e.segs.map((s) => [s.tOffsetMs || 0, s.utf8 || ""]));
          return cue;
        }).filter((c) => c[2]);
        if (cues.length) window.postMessage({ notchCues: cues }, "*");
      } catch { /* not the JSON format */ }
    };
    const fetch0 = window.fetch;
    window.fetch = async function (...a) {
      const r = await fetch0.apply(this, a);
      try { const u = typeof a[0] === "string" ? a[0] : a[0]?.url; if (isTrack(u)) r.clone().text().then(take); } catch {}
      return r;
    };
    const open0 = XMLHttpRequest.prototype.open, send0 = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (m, u, ...r) { this.notchTrack = isTrack(String(u)); return open0.call(this, m, u, ...r); };
    XMLHttpRequest.prototype.send = function (...a) {
      if (this.notchTrack) this.addEventListener("load", () => { try { take(this.responseText); } catch {} });
      return send0.apply(this, a);
    };
  }

  addEventListener("playing", () => { send(); timer ||= setInterval(send, 2000); }, true);
  addEventListener("pause", () => { send(); clearInterval(timer); timer = 0; }, true);
})();
