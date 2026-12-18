import AppKit
import CoreImage

struct Track: Equatable {
    var title = "", artist = ""
    var playing = false
    var duration = 0.0, elapsed = 0.0, rate = 1.0
    var timestamp = Date()

    func position(at now: Date) -> Double {
        let p = playing ? elapsed + now.timeIntervalSince(timestamp) * (rate > 0 ? rate : 1) : elapsed
        return min(max(p, 0), duration > 0 ? duration : .greatestFiniteMagnitude)
    }
}

/// Shows one of two sources. The Chrome extension knows which tab is really playing; macOS (through the bridge
/// process, see Helper/NowPlaying.m) knows every app but sees Chrome as a single player, and is the fallback.
final class Player: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage? {
        didSet { tint = artwork.flatMap(Self.dominant) ?? .white; glow = artwork.flatMap(Self.tiny) }
    }
    /// The artwork shrunk to a few pixels: blown up, it is just its colors, for the card's background.
    private(set) var glow: NSImage?
    /// Color of the played part of the bar, taken from the artwork (a video's thumbnail) and brightened to
    /// stand out on black.
    private(set) var tint = NSColor.white

    private var process: Process?
    private var input: FileHandle?
    private var buffer = Data()
    private var failures = 0

    private struct Source { var track: Track?; var art: NSImage?; var artKey = ""; var key = ""; var bundle = ""; var caption = ""; var cc = false }
    private var system = Source(), tab = Source()
    /// The captions line(s) YouTube shows right now, when the shown track is a tab with CC turned on.
    @Published private(set) var caption = ""
    /// True when the shown track comes from a Chrome tab.
    private(set) var fromTab = false
    var chrome: ChromeSource?

    func start() {
        guard let script = Bundle.main.path(forResource: "nowplaying", ofType: "pl"),
              let lib = Bundle.main.path(forResource: "NowPlaying", ofType: "dylib") else { return }
        let p = Process(), out = Pipe(), inp = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        p.arguments = [script, lib]
        p.standardOutput = out
        p.standardInput = inp
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.receive(d) }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.helperDied() }
        }
        buffer.removeAll()
        do { try p.run() } catch { return }
        process = p
        input = inp.fileHandleForWriting
    }

    private func helperDied() {
        track = nil; input = nil
        failures += 1
        guard failures <= 5 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(failures) * 2) { self.start() }
    }

    private func receive(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<nl])
            buffer = Data(buffer[(nl + 1)...])
            if let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { apply(o) }
        }
    }

    /// From macOS.
    func apply(_ o: [String: Any]) {
        failures = 0
        update(&system, o)
        choose()
    }

    /// From the Chrome extension; nil when it has nothing or is gone.
    func applyTab(_ o: [String: Any]?) {
        update(&tab, o ?? [:])
        tab.key = o?["key"] as? String ?? ""
        tab.caption = o?["caption"] as? String ?? ""
        tab.cc = (o?["cc"] as? Int ?? 0) != 0
        choose()
    }

    private func update(_ s: inout Source, _ o: [String: Any]) {
        guard let title = o["title"] as? String, !title.isEmpty else { s = Source(); return }
        s.bundle = o["bundle"] as? String ?? ""
        func num(_ k: String) -> Double { (o[k] as? NSNumber)?.doubleValue ?? 0 }
        let t = Track(title: title, artist: o["artist"] as? String ?? "", playing: num("playing") != 0,
                      duration: num("duration"), elapsed: num("elapsed"), rate: num("rate"),
                      timestamp: o["timestamp"] != nil ? Date(timeIntervalSince1970: num("timestamp")) : Date())
        if t.title != s.track?.title { s.art = nil; s.artKey = "" }
        s.track = t
        if let a = o["artwork"] as? String, !a.isEmpty, a != s.artKey, let d = Data(base64Encoded: a) {
            s.artKey = a
            s.art = NSImage(data: d)
        }
    }

    /// A playing tab wins; otherwise whatever macOS says is playing; otherwise the paused tab, then macOS.
    private func choose() {
        let useTab = tab.track.map { $0.playing || system.track?.playing != true } ?? false
        fromTab = useTab
        var s = useTab ? tab : system
        // Same track on both: macOS often has better artwork.
        if useTab, s.art == nil, system.track?.title == s.track?.title { s.art = system.art }
        if s.track != track { track = s.track }
        let c = useTab && s.track?.playing == true ? s.caption : ""
        if c != caption { caption = c }
        updateHasCaptions()
        if s.art !== artwork { artwork = s.art }
    }

    /// The artwork shrunk to a few pixels, then blown up and blurred: just its colors, softly spread.
    private static func tiny(_ img: NSImage) -> NSImage? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        func draw(_ src: CGImage, _ w: Int, _ h: Int) -> CGImage? {
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.interpolationQuality = .high
            ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
            return ctx.makeImage()
        }
        guard let small = draw(cg, 8, 8), let big = draw(small, 180, 86) else { return nil }
        let blurred = CIImage(cgImage: big).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14])
            .cropped(to: CGRect(x: 0, y: 0, width: 180, height: 86))
        guard let out = CIContext().createCGImage(blurred, from: blurred.extent) else { return nil }
        return NSImage(cgImage: out, size: .init(width: 180, height: 86))
    }

    private static func dominant(_ img: NSImage) -> NSColor? {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        // Average weighted by colorfulness, so gray/black areas don't drown the main color.
        var sum = (0.0, 0.0, 0.0), total = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let (r, g, b) = (Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255)
            let w = max(r, g, b) - min(r, g, b)
            sum = (sum.0 + r * w, sum.1 + g * w, sum.2 + b * w)
            total += w
        }
        guard total > Double(n * n) * 0.04 else { return .white }
        let c = NSColor(srgbRed: sum.0 / total, green: sum.1 / total, blue: sum.2 / total, alpha: 1)
        return NSColor(hue: c.hueComponent, saturation: min(max(c.saturationComponent, 0.5), 0.8), brightness: 1, alpha: 1)
    }

    func send(_ command: String) {
        if fromTab {
            if command == "toggle" { chrome?.send("toggle", key: tab.key); return }
            // Previous/next go through macOS, like the keyboard's F7/F9: Chrome hands them to the playing page.
            guard command == "next" || command == "prev" else { return }
        }
        try? input?.write(contentsOf: Data((command + "\n").utf8))
    }

    /// True when the shown tab has captions to show (YouTube with CC on).
    @Published private(set) var hasCaptions = false
    /// True when the shown tab's captions track is followed, so the card can step to the previous or next line.
    @Published private(set) var stepsByLine = false
    private func updateHasCaptions() {
        let v = fromTab && (tab.cc || cues[tab.key] != nil || !tab.caption.isEmpty)
        if v != hasCaptions { hasCaptions = v }
        let r = fromTab && tab.cc && cues[tab.key] != nil
        if r != stepsByLine { stepsByLine = r }
    }

    /// The previous/next buttons and the ← → keys: by line while captions show (`byLine`, with the captions
    /// track followed), otherwise by track, like the keyboard's F7/F9.
    func step(forward: Bool, byLine: Bool) {
        if byLine && stepsByLine { forward ? nextLine() : previousLine() } else { send(forward ? "next" : "prev") }
    }

    /// Goes back to the start of the line being said, or of the one before when that line has only just started,
    /// so pressing again steps further back.
    func previousLine() {
        guard stepsByLine, let t = track, let list = cues[tab.key] else { return }
        let p = t.position(at: Date())
        guard var line = list.last(where: { $0.start <= p }) else { return }
        if p - line.start < 1.5, let earlier = list.last(where: { $0.start < line.start }) { line = earlier }
        seek(to: line.start)
    }

    /// Goes to the start of the next line.
    func nextLine() {
        guard stepsByLine, let t = track, let list = cues[tab.key] else { return }
        let p = t.position(at: Date())
        if let line = list.first(where: { $0.start > p + 0.05 }) { seek(to: line.start) }
    }

    /// One captions line: its full text and how many characters have been said so far.
    struct CaptionLine: Equatable { var text: String; var shown: Int }

    private struct Cue { var start: Double, end: Double, text: String; var words: [(Double, String)] }
    /// Captions tracks by tab key, in seconds.
    private var cues: [String: [Cue]] = [:]

    func applyCues(_ key: String, _ list: [[Any]]) {
        let c = list.compactMap { e -> Cue? in
            guard e.count >= 3, let a = (e[0] as? NSNumber)?.doubleValue, let b = (e[1] as? NSNumber)?.doubleValue,
                  let t = e[2] as? String else { return nil }
            let words = (e.count > 3 ? e[3] as? [[Any]] : nil)?.compactMap { w -> (Double, String)? in
                guard w.count == 2, let o = (w[0] as? NSNumber)?.doubleValue, let s = w[1] as? String else { return nil }
                return (o / 1000, s)
            } ?? []
            return Cue(start: a / 1000, end: b / 1000, text: t, words: words)
        }
        cues[key] = c.isEmpty ? nil : c
        updateHasCaptions()
    }

    /// The captions for this moment: from the downloaded track when there is one (it keeps working while the
    /// YouTube page is hidden), otherwise the lines the page shows. Empty unless a tab with CC on is playing.
    /// Text appears word by word as it is said: on YouTube's own timing when it has one, otherwise spread over the
    /// line's time, longer words taking longer.
    func captionNow(at now: Date = Date()) -> [CaptionLine] {
        guard fromTab, let t = track, t.playing else { return [] }
        guard let list = cues[tab.key] else {
            return caption.isEmpty ? [] : caption.split(separator: "\n").map { CaptionLine(text: String($0), shown: $0.count) }
        }
        guard tab.cc else { return [] }
        let p = t.position(at: now)
        let active = list.filter { $0.start <= p && p < $0.end }
        guard let newest = active.last else { return [] }
        // Lines already on screen (an older line still showing, or the line before) stay whole;
        // only the new words appear one by one.
        let before = list.last { $0.start < newest.start && $0.end > newest.start - 1 }
        var old = active.dropLast().flatMap { lines($0.text) }
        let seen = Set(old + (before.map { lines($0.text) } ?? []))
        let mine = lines(newest.text)
        let kept = mine.prefix { seen.contains($0) }
        old.removeAll { kept.contains($0) }
        let fresh = Array(mine.dropFirst(kept.count))
        let freshText = fresh.joined(separator: "\n")
        let skip = newest.text.count - freshText.count

        let into = p - newest.start
        var shown: Int
        if !newest.words.isEmpty {
            // YouTube timed each word.
            let said = newest.words.filter { $0.0 <= into }.map(\.1).joined()
            shown = said.trimmingCharacters(in: .whitespaces).count - skip
        } else {
            // Spread the words over most of the line's time (the rest is a pause), longer words taking longer.
            shown = Int(into / max((newest.end - newest.start) * 0.85, 0.1) * Double(freshText.count))
        }
        let chars = Array(freshText)
        shown = min(max(shown, 1), chars.count)
        while shown < chars.count, !chars[shown].isWhitespace { shown += 1 }

        var out = (old + kept).map { CaptionLine(text: $0, shown: $0.count) }
        var left = shown
        for l in fresh {
            out.append(CaptionLine(text: l, shown: min(max(left, 0), l.count)))
            left -= l.count + 1
        }
        // Two lines at most, newest at the bottom.
        return Array(out.suffix(2))
    }

    /// When the captions will next change (a line starts or ends, or another word appears), so the display
    /// can sleep until then instead of checking all the time.
    func nextCaptionChange(after now: Date = Date()) -> Date? {
        guard fromTab, let t = track, t.playing, tab.cc, let list = cues[tab.key] else { return nil }
        let p = t.position(at: now), speed = t.rate > 0 ? t.rate : 1
        var next = Double.infinity
        func consider(_ x: Double) { if x > p + 0.001, x < next { next = x } }
        for c in list where c.end > p && c.start < p + 30 {
            consider(c.start)
            consider(c.end)
            guard c.start <= p else { continue }
            if !c.words.isEmpty {
                c.words.forEach { consider(c.start + $0.0) }
            } else {
                // Spread words: each word appears when the reveal reaches its first letter.
                let chars = Array(c.text), span = max((c.end - c.start) * 0.85, 0.1)
                for (i, ch) in chars.enumerated() where i > 0 && ch.isWhitespace {
                    consider(c.start + Double(i) / Double(chars.count) * span)
                }
            }
        }
        return next.isFinite ? now.addingTimeInterval((next - p) / speed) : nil
    }

    /// What the player knows right now, for troubleshooting (`kill -USR1` the app).
    var debugState: [String: Any] {
        let t = track
        return ["fromTab": fromTab, "title": t?.title ?? "", "playing": t?.playing ?? false, "position": t?.position(at: Date()) ?? 0,
                "tabKey": tab.key, "cc": tab.cc, "pageCaption": tab.caption, "hasCaptions": hasCaptions,
                "cueTracks": cues.mapValues { $0.count }, "now": captionNow().map(\.text)]
    }

    private func lines(_ text: String) -> [String] {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Brings up where the sound comes from: the Chrome tab, or the app.
    func reveal() {
        if fromTab { chrome?.send("reveal", key: tab.key); return }
        NSRunningApplication.runningApplications(withBundleIdentifier: system.bundle).first?.activate()
    }

    func seek(to seconds: Double) {
        if fromTab {
            tab.track?.elapsed = seconds
            tab.track?.timestamp = Date()
            chrome?.send("seek", key: tab.key, seconds: seconds)
        } else {
            system.track?.elapsed = seconds
            system.track?.timestamp = Date()
            try? input?.write(contentsOf: Data("seek \(seconds)\n".utf8))
        }
        choose()
    }
}
