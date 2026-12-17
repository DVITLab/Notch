import AppKit
import SwiftUI

/// Renders the README pictures into docs/ from the real views, with made-up songs (`./build.sh docs`).
func renderDocs(_ dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    func save<V: View>(_ view: V, _ size: CGSize, _ name: String) {
        let v = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        v.frame = .init(origin: .zero, size: size)
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v
        RunLoop.main.run(until: Date() + 0.8)
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try! r.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
    func cover(_ a: NSColor, _ b: NSColor, _ symbol: String) -> String {
        let img = NSImage(size: .init(width: 240, height: 240), flipped: false) { rect in
            NSGradient(starting: a, ending: b)!.draw(in: rect, angle: -45)
            let cfg = NSImage.SymbolConfiguration(pointSize: 110, weight: .semibold).applying(.init(paletteColors: [.white.withAlphaComponent(0.9)]))
            if let s = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                s.draw(in: NSRect(x: (240 - s.size.width) / 2, y: (240 - s.size.height) / 2, width: s.size.width, height: s.size.height))
            }
            return true
        }
        let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
        return rep.representation(using: .png, properties: [:])!.base64EncodedString()
    }
    let wallpaper = LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.35), Color(red: 0.05, green: 0.30, blue: 0.55), Color(red: 0.55, green: 0.35, blue: 0.70)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
    let s = NotchState(); s.notch = .init(width: 179, height: 32); s.open = true

    /// The top of a screen: menu bar, the notch, and the card under it.
    func scene(_ p: Player) -> some View {
        ZStack(alignment: .top) {
            wallpaper
            Rectangle().fill(.black.opacity(0.25)).frame(height: 32)
            UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10).fill(.black).frame(width: 179, height: 32)
            RootView(state: s, player: p).frame(width: NotchState.panel.width, height: NotchState.panel.height)
        }
    }

    let music = Player()
    music.apply(["bundle": "x", "title": "Midnight Drive", "artist": "Neon Avenue", "playing": 1, "duration": 214, "elapsed": 83,
                 "rate": 1, "canNext": 1, "canPrev": 1, "timestamp": Date().timeIntervalSince1970,
                 "artwork": cover(.systemPink, .systemOrange, "music.note")])
    save(scene(music), .init(width: 640, height: 250), "player.png")

    let lesson = Player()
    lesson.applyTab(["key": "1:0", "title": "Small Talk at Work | English Listening Practice", "artist": "youtube.com",
                     "playing": 1, "duration": 1260, "elapsed": 312, "rate": 1, "cc": 1, "timestamp": Date().timeIntervalSince1970,
                     "artwork": cover(.systemTeal, .systemIndigo, "captions.bubble.fill")])
    save(scene(lesson), .init(width: 640, height: 250), "youtube.png")

    let cm = Captions.Model()
    cm.lines = [.init(text: "So how was your weekend?", shown: 24), .init(text: "Pretty good, I finally got some rest", shown: 21)]
    let video = ZStack(alignment: .bottom) {
        LinearGradient(colors: [Color(red: 0.95, green: 0.75, blue: 0.35), Color(red: 0.85, green: 0.45, blue: 0.30), Color(red: 0.30, green: 0.20, blue: 0.35)],
                       startPoint: .top, endPoint: .bottom)
        Circle().fill(.white.opacity(0.18)).frame(width: 260).offset(x: -220, y: -170)
        Circle().fill(.black.opacity(0.12)).frame(width: 380).offset(x: 260, y: -40)
        VStack(spacing: 10) {
            CaptionView(model: cm).frame(width: 760, height: 90)
            // A Dock.
            HStack(spacing: 10) {
                ForEach([Color.blue, .green, .orange, .red, .purple, .gray, .teal], id: \.self) {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill($0.gradient).frame(width: 48, height: 48)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.25)))
            .padding(.bottom, 6)
        }
    }
    save(video, .init(width: 820, height: 330), "captions.png")
}
