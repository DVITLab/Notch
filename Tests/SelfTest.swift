import AppKit
import SwiftUI

/// Tests the player logic and real clicks, and renders UI snapshots.
func runSelfTest() {
    if CommandLine.arguments[1] == "--relay" { ChromeSource.relay(path: CommandLine.arguments[2]) }
    _ = NSApplication.shared
    if CommandLine.arguments.count > 2, CommandLine.arguments[2] == "--docs" {
        renderDocs(URL(fileURLWithPath: CommandLine.arguments[1])); exit(0)
    }
    let out = URL(fileURLWithPath: CommandLine.arguments[1])
    var failed = false
    func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed = true } }

    let art = NSImage(size: .init(width: 80, height: 80), flipped: false) { NSColor.systemOrange.setFill(); $0.fill(); return true }
    let p = Player()
    var o: [String: Any] = ["bundle": "x", "title": "A sample song with a very long title to test the scrolling text",
                            "artist": "Sample Artist", "playing": 1, "duration": 240, "elapsed": 60, "rate": 1,
                            "timestamp": Date().timeIntervalSince1970 - 30]
    p.apply(o)
    check("playback position", abs(p.track!.position(at: Date()) - 90) < 1)
    p.apply(["bundle": ""]); check("clears when nothing plays", p.track == nil)
    o["artwork"] = art.tiffRepresentation!.base64EncodedString(); p.apply(o)
    check("bar color follows the artwork", p.tint != .white)
    check("the card background takes the artwork colors", p.glow.map { $0.size.width > 100 } == true)
    // Chrome tabs: frames go through a real relay process and socket, as Chrome would send them.
    let chrome = ChromeSource(), sock = out.appendingPathComponent("t.sock").path
    let tp = Player(); tp.chrome = chrome
    chrome.onTrack = { tp.applyTab($0) }
    chrome.onCues = { tp.applyCues($0, $1) }
    chrome.start(path: sock)
    let relay = Process(), toRelay = Pipe(), fromRelay = Pipe()
    relay.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    relay.arguments = ["--relay", sock]
    relay.standardInput = toRelay; relay.standardOutput = fromRelay
    try! relay.run()
    func frame(_ o: Any) -> Data { let b = try! JSONSerialization.data(withJSONObject: o); return Data((0..<4).map { UInt8(b.count >> (8 * $0) & 255) }) + b }
    func tabSays(_ title: String?, playing: Int, caption: String = "") {
        let t: Any = title.map { ["key": "7:0", "title": $0, "artist": "youtube.com", "playing": playing, "duration": 300, "elapsed": 10, "rate": 1, "caption": caption, "cc": 1, "timestamp": Date().timeIntervalSince1970] } ?? NSNull()
        toRelay.fileHandleForWriting.write(frame(["track": t]))
        RunLoop.main.run(until: Date() + 0.5)
    }
    tp.apply(["bundle": "com.google.Chrome", "title": "Facebook video", "playing": 0, "duration": 60])
    tabSays("YouTube song", playing: 1, caption: "And that is how\nwe learn English")
    check("captions come from the playing tab", tp.caption == "And that is how\nwe learn English")
    check("a playing tab beats what macOS reports for Chrome", tp.track?.title == "YouTube song" && tp.fromTab)
    func nextCommand() -> [String: Any]? {
        let len = fromRelay.fileHandleForReading.readData(ofLength: 4)
        return try? JSONSerialization.jsonObject(with: fromRelay.fileHandleForReading.readData(ofLength: Int(len[0]))) as? [String: Any]
    }
    let first = nextCommand()
    check("focus setting is sent on connect", first?["cmd"] as? String == "focus" && first?["on"] as? Bool == false)
    chrome.focus = true
    check("focus setting follows the menu", nextCommand()?["on"] as? Bool == true)
    tp.send("toggle")
    let cmd = nextCommand()
    check("buttons go to that tab", cmd?["cmd"] as? String == "toggle" && cmd?["key"] as? String == "7:0")
    tp.reveal()
    check("clicking the title goes to the tab", nextCommand()?["cmd"] as? String == "reveal")
    toRelay.fileHandleForWriting.write(frame(["cues": ["key": "7:0", "list": [[9000, 12000, "Hello there"], [11000, 14000, "how are you"], [20000, 21000, "later"]]]]))
    tabSays("YouTube song", playing: 1, caption: "frozen page text")
    let lines = tp.captionNow(at: Date().addingTimeInterval(0.8))
    check("captions follow the video clock, newest two lines", lines.map(\.text) == ["Hello there", "how are you"])
    check("an older line is fully shown, the new one shows whole words so far", lines.first?.shown == 11 && [3, 7].contains(lines.last?.shown ?? 0))
    check("CC button shows for a tab with captions", tp.hasCaptions)
    check("captions are empty between cues", tp.captionNow(at: Date().addingTimeInterval(5)).isEmpty)
    toRelay.fileHandleForWriting.write(frame(["cues": ["key": "7:0", "list": [[9000, 15000, "we learn English", [[0, "we"], [1500, " learn"], [3000, " English"]]]]]]))
    tabSays("YouTube song", playing: 1, caption: "")
    check("auto captions appear word by word as they are said", tp.captionNow(at: Date().addingTimeInterval(0.7)).first?.shown == 8)
    // The older line runs long and overlaps the new one: only the new one appears word by word.
    toRelay.fileHandleForWriting.write(frame(["cues": ["key": "7:0", "list": [[5000, 20000, "first line here"], [10000, 16000, "second line now"]]]]))
    tabSays("YouTube song", playing: 1, caption: "")
    let both = tp.captionNow(at: Date().addingTimeInterval(0.2))
    let due = tp.nextCaptionChange(after: Date())!.timeIntervalSinceNow
    check("sleeps until the next word is due (\(String(format: "%.2f", due))s)", due > 0.5 && due < 2.1)
    check("an older line still showing stays whole", both.first == .init(text: "first line here", shown: 15) && (both.last?.shown ?? 99) < 15)
    // A line that repeats the one before it, plus a new one: only the new one appears word by word.
    toRelay.fileHandleForWriting.write(frame(["cues": ["key": "7:0", "list": [[7000, 10000, "we learn English"], [10000, 16000, "we learn English\nevery single day"]]]]))
    tabSays("YouTube song", playing: 1, caption: "")
    let roll = tp.captionNow(at: Date().addingTimeInterval(0.2))
    check("a repeated line stays whole", roll.first == .init(text: "we learn English", shown: 16) && roll.last?.text == "every single day" && (roll.last?.shown ?? 99) < 16)
    check("previous/next line with CC on", tp.stepsByLine)
    tp.previousLine()
    let back = nextCommand()
    check("a line just started: back to the line before", back?["cmd"] as? String == "seek" && back?["t"] as? Double == 7)
    tp.applyTab(["key": "7:0", "title": "YouTube song", "playing": 1, "duration": 300, "elapsed": 14, "rate": 1, "cc": 1])
    tp.previousLine()
    check("mid-line: back to the start of that line", nextCommand()?["t"] as? Double == 10)
    tp.applyTab(["key": "7:0", "title": "YouTube song", "playing": 1, "duration": 300, "elapsed": 8, "rate": 1, "cc": 1])
    tp.nextLine()
    check("forward goes to the next line", nextCommand()?["t"] as? Double == 10)
    let cap = Captions(player: tp)
    RunLoop.main.run(until: Date() + 0.1)
    check("caption clock runs while captions can show", cap.isTicking)
    cap.enabled = false
    check("caption clock stops when the CC button is off", !cap.isTicking)
    cap.enabled = true
    check("no captions when CC is off", { tp.applyTab(["key": "7:0", "title": "YouTube song", "playing": 1, "duration": 300, "elapsed": 10, "cc": 0]); return tp.captionNow().isEmpty }())
    check("no line buttons when CC is off", !tp.stepsByLine)
    tabSays("YouTube song", playing: 0, caption: "still here")
    check("no captions while paused", tp.caption.isEmpty)
    RunLoop.main.run(until: Date() + 0.1)
    check("caption clock stops while paused", !cap.isTicking)
    tp.apply(["bundle": "com.spotify.client", "title": "Spotify song", "playing": 1, "duration": 200])
    check("falls back to macOS when no tab plays", tp.track?.title == "Spotify song" && !tp.fromTab)
    RunLoop.main.run(until: Date() + 0.1)
    check("caption clock stays off for music without captions", !cap.isTicking)
    tabSays(nil, playing: 0)
    tp.apply(["bundle": "com.spotify.client", "title": "Spotify song", "playing": 0, "duration": 200])
    check("macOS alone when the extension has nothing", tp.track?.title == "Spotify song")
    tabSays("YouTube song", playing: 1)
    try? toRelay.fileHandleForWriting.close()
    RunLoop.main.run(until: Date() + 0.5)
    check("back to macOS when Chrome quits", tp.track?.title == "Spotify song")
    unlink(sock)

    let f = { Marquee.offset(at: $0, overflow: 60) }
    check("marquee back and forth", f(1) == 0 && f(2.5) == 30 && f(4) == 60 && f(6) == 30 && f(7.1) < 1 && Marquee.offset(at: 3, overflow: -5) == 0)

    let s = NotchState(); s.notch = .init(width: 179, height: 32)
    func shot(_ name: String) {
        let v = NSHostingView(rootView: RootView(state: s, player: p).background(Color.teal))
        v.frame = .init(origin: .zero, size: NotchState.panel)
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = v
        RunLoop.main.run(until: Date() + 0.6)
        let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
        v.cacheDisplay(in: v.bounds, to: r)
        try! r.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
    }
    let cm = Captions.Model(); cm.lines = [.init(text: "always safe at work.", shown: 20), .init(text: "Lesson learned. I still laugh", shown: 22)]
    let cv = NSHostingView(rootView: CaptionView(model: cm).background(LinearGradient(colors: [.yellow, .black], startPoint: .leading, endPoint: .trailing)))
    cv.frame = .init(x: 0, y: 0, width: 700, height: 160)
    let cwin = NSWindow(contentRect: cv.frame, styleMask: .borderless, backing: .buffered, defer: false)
    cwin.contentView = cv
    RunLoop.main.run(until: Date() + 0.5)
    let cr = cv.bitmapImageRepForCachingDisplay(in: cv.bounds)!
    cv.cacheDisplay(in: cv.bounds, to: cr)
    try! cr.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("captions.png"))
    shot("rest"); s.open = true; shot("playlist")

    // Real mouse events through the same kind of window the app uses.
    let panel = NotchPanel(contentRect: .init(origin: .zero, size: NotchState.panel), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let host = Hosting(rootView: RootView(state: s, player: p))
    host.sizingOptions = []; host.safeAreaRegions = []
    var menus = 0; host.onRightClick = { menus += 1 }
    panel.contentView = host
    panel.setFrameOrigin(.init(x: -3000, y: -3000)); panel.orderFrontRegardless()
    RunLoop.main.run(until: Date() + 0.6)
    func send(_ types: [NSEvent.EventType], _ x: CGFloat, _ y: CGFloat) {
        for t in types {
            panel.sendEvent(NSEvent.mouseEvent(with: t, location: .init(x: x, y: NotchState.panel.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            RunLoop.main.run(until: Date() + 0.15)
        }
    }
    // Scan downward for the bar, so layout tweaks don't break the test.
    let before = p.track!.position(at: Date())
    for y in stride(from: CGFloat(110), to: 165, by: 4) where abs(p.track!.position(at: Date()) - before) < 5 { send([.leftMouseDown, .leftMouseUp], 265, y) }
    let sought = p.track!.position(at: Date())
    check("clicking the seek bar seeks", sought > 150 && sought < 210)
    send([.rightMouseDown, .rightMouseUp], 120, 80); check("right-click opens options", menus == 1)
    var outputs = 0; s.showOutputs = { outputs += 1 }; s.manyOutputs = true
    for y in stride(from: CGFloat(150), to: 200, by: 8) { for x in stride(from: CGFloat(380), to: 250, by: -8) where outputs == 0 { send([.leftMouseDown, .leftMouseUp], x, y) } }
    check("AirPlay button opens the output list", outputs == 1)
    let now = Output.current
    check("lists outputs including the current one", Output.devices.contains { $0.id == now && !$0.name.isEmpty })
    check("selecting an output works", Output.select(now) && Output.current == now)
    panel.orderOut(nil)

    o["playing"] = 0; p.apply(o); shot("video-paused")
    tp.applyTab(["key": "7:0", "title": "English lesson with captions", "artist": "youtube.com", "playing": 1, "duration": 300, "elapsed": 10, "cc": 1])
    let tv = NSHostingView(rootView: RootView(state: s, player: tp).background(Color.teal))
    tv.frame = .init(origin: .zero, size: NotchState.panel)
    let tw = NSWindow(contentRect: tv.frame, styleMask: .borderless, backing: .buffered, defer: false)
    tw.contentView = tv
    RunLoop.main.run(until: Date() + 0.6)
    let tr = tv.bitmapImageRepForCachingDisplay(in: tv.bounds)!
    tv.cacheDisplay(in: tv.bounds, to: tr)
    try! tr.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("tab-cc.png"))
    // The CC badge floats above the end of the bar, outside that row: it must still take clicks.
    var flips = 0; s.toggleCaptions = { flips += 1 }
    let ccPanel = NotchPanel(contentRect: .init(origin: .zero, size: NotchState.panel), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    ccPanel.contentView = Hosting(rootView: RootView(state: s, player: tp))
    ccPanel.setFrameOrigin(.init(x: -3000, y: -3000)); ccPanel.orderFrontRegardless()
    RunLoop.main.run(until: Date() + 0.6)
    for (t, y) in [(NSEvent.EventType.leftMouseDown, 120.0), (.leftMouseUp, 120.0)] {
        ccPanel.sendEvent(NSEvent.mouseEvent(with: t, location: .init(x: 318, y: NotchState.panel.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: ccPanel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        RunLoop.main.run(until: Date() + 0.15)
    }
    check("the CC badge above the bar takes clicks", flips == 1)
    exit(failed ? 1 : 0)
}
