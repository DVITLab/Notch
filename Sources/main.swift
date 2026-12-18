import AppKit
import Combine
import CoreAudio
import ServiceManagement
import SwiftUI

final class NotchState: ObservableObject {
    static let card = CGSize(width: 360, height: 172)
    /// Gap between the menu bar and the card.
    static let gap: CGFloat = 8
    static let panel = CGSize(width: 400, height: 240)

    @Published var open = false
    @Published var notch = CGSize(width: 180, height: 32)
    @Published var menuHeight: CGFloat = 33
    var showOutputs: (() -> Void)?
    /// The AirPlay button shows only when there is somewhere else to play; checked each time the card opens.
    @Published var manyOutputs = false
    var toggleCaptions: (() -> Void)?
    @Published var captionsOn = true

    var size: CGSize { open ? Self.card : notch }
    var cardTop: CGFloat { open ? menuHeight + Self.gap : 0 }
}

final class NotchPanel: NSPanel {
    /// True only while the card is open, so ← and → reach it. Being a non-activating panel, it takes the keys
    /// without bringing Notch to the front.
    var takesKeys = false
    override var canBecomeKey: Bool { takesKeys }
    override var canBecomeMain: Bool { false }
    // Keep AppKit from pushing the window below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
}

final class Hosting: NSHostingView<RootView> {
    var onRightClick: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func rightMouseDown(with event: NSEvent) { onRightClick?() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var debugDump: DispatchSourceSignal?
    let state = NotchState()
    let player = Player()
    let chrome = ChromeSource()
    private var captions: Captions!

    private var panel: NotchPanel!
    private var bag = Set<AnyCancellable>()
    private var monitor: Any?
    private var keys: Any?
    private var openTimer: Timer?
    private var pendingOpen: DispatchWorkItem?
    private var outsideSince: Date?
    private var menuOpen = false

    func applicationDidFinishLaunching(_ n: Notification) {
        panel = NotchPanel(contentRect: .init(origin: .zero, size: NotchState.panel),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]

        let host = Hosting(rootView: RootView(state: state, player: player))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.onRightClick = { [weak self] in self?.popMenu() }
        state.showOutputs = { [weak self] in self?.popOutputs() }
        panel.contentView = host

        player.$track.receive(on: DispatchQueue.main).sink { [weak self] t in
            if t == nil { self?.close() }
        }.store(in: &bag)

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.place() }
        // Only tracks the mouse position; no Accessibility permission needed.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in self?.mouseMoved() }
        // While the card is open: ← or A and → or D do what its previous and next buttons do, S plays or pauses.
        // Keys by position (key codes), so they stay put on any keyboard layout.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, self.state.open, e.window === self.panel,
                  e.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return e }
            switch e.keyCode {
            case 123, 0: self.player.step(forward: false, byLine: self.state.captionsOn)
            case 124, 2: self.player.step(forward: true, byLine: self.state.captionsOn)
            case 1: self.player.send("toggle")
            default: break
            }
            return nil
        }

        place()
        player.start()
        player.chrome = chrome
        chrome.onTrack = { [weak self] in self?.player.applyTab($0) }
        chrome.onCues = { [weak self] in self?.player.applyCues($0, $1) }
        // `kill -USR1 <pid>` writes what the player knows to debug.json, for troubleshooting.
        signal(SIGUSR1, SIG_IGN)
        let dump = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        dump.setEventHandler { [weak self] in
            guard let self else { return }
            var d = self.player.debugState
            d["captionsTicking"] = self.captions.isTicking
            d["captionsEnabled"] = self.captions.enabled
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Notch/debug.json")
            try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]).write(to: url)
        }
        dump.resume()
        debugDump = dump
        chrome.focus = UserDefaults.standard.object(forKey: "focusMode") as? Bool ?? true
        chrome.start()
        captions = Captions(player: player)
        captions.enabled = UserDefaults.standard.object(forKey: "captions") as? Bool ?? true
        state.captionsOn = captions.enabled
        state.toggleCaptions = { [weak self] in self?.flipCaptions() }
        ChromeSource.registerHost()
        // Open at login by default; done once, so turning it off in the menu sticks.
        if !UserDefaults.standard.bool(forKey: "loginSet") {
            try? SMAppService.mainApp.register()
            UserDefaults.standard.set(SMAppService.mainApp.status == .enabled, forKey: "loginSet")
        }
    }

    /// Opening the app again shows the options, which is the way in when nothing is playing.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        DispatchQueue.main.async { self.popMenu() }
        return false
    }

    /// Only shown on a screen with a notch.
    private func place() {
        guard let s = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }),
              let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea else { close(); panel.orderOut(nil); return }
        state.notch = .init(width: r.minX - l.maxX, height: s.safeAreaInsets.top)
        state.menuHeight = max(s.safeAreaInsets.top, s.frame.maxY - s.visibleFrame.maxY)
        let size = NotchState.panel
        panel.setFrame(.init(x: (l.maxX + r.minX) / 2 - size.width / 2, y: s.frame.maxY - size.height,
                             width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    private func zone(width: CGFloat, from top: CGFloat, to bottom: CGFloat) -> NSRect {
        .init(x: panel.frame.midX - width / 2, y: panel.frame.maxY - bottom, width: width, height: bottom - top + 2)
    }
    private var overNotch: Bool {
        // While open, include the gap so moving from the notch to the card doesn't close it.
        zone(width: state.notch.width, from: 0, to: max(state.notch.height, state.cardTop)).contains(NSEvent.mouseLocation)
    }
    private var overCard: Bool {
        zone(width: state.size.width, from: state.cardTop, to: state.cardTop + state.size.height).contains(NSEvent.mouseLocation)
    }

    private func mouseMoved() {
        guard panel.isVisible, !state.open, player.track != nil, pendingOpen == nil, overNotch else { return }
        // Wait a beat so merely passing over the notch doesn't open the card.
        let w = DispatchWorkItem { [weak self] in
            self?.pendingOpen = nil
            if self?.overNotch == true, NSEvent.pressedMouseButtons == 0 { self?.open() }
        }
        pendingOpen = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: w)
    }

    private func open() {
        guard !state.open, player.track != nil else { return }
        state.manyOutputs = Output.devices.count >= 2
        state.open = true
        panel.takesKeys = true
        panel.makeKey()
        panel.ignoresMouseEvents = false
        outsideSince = nil
        let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.track() }
        RunLoop.main.add(t, forMode: .common)
        openTimer = t
    }

    /// While open: transparent areas let clicks through, and the card closes when the mouse leaves.
    private func track() {
        let inside = overNotch || overCard
        let busy = menuOpen || NSEvent.pressedMouseButtons != 0
        if !busy, panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if inside || busy { outsideSince = nil; return }
        if let o = outsideSince { if Date().timeIntervalSince(o) > 0.35 { close() } } else { outsideSince = Date() }
    }

    private func close() {
        openTimer?.invalidate(); openTimer = nil
        panel.ignoresMouseEvents = true
        if state.open { state.open = false }
        giveBackKeys()
    }

    /// Hands the keyboard back to the app in front: taking the panel off screen and back does that. Done once
    /// the card has shrunk back behind the notch, so it doesn't show.
    private func giveBackKeys() {
        guard panel.takesKeys else { return }
        panel.takesKeys = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [self] in
            guard !state.open, panel.isKeyWindow, panel.isVisible else { return }
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
    }

    private func popMenu() {
        let m = NSMenu()
        func item(_ t: String, _ a: Selector, _ on: Bool = false) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: "")
            i.target = self
            i.state = on ? .on : .off
            m.addItem(i)
        }
        let f = NSMenuItem(title: "Focus Mode", action: #selector(flipFocus), keyEquivalent: "")
        f.target = self
        f.state = chrome.focus ? .on : .off
        m.addItem(f)
        item("Open at Login", #selector(flipLogin), SMAppService.mainApp.status == .enabled)
        m.addItem(.separator())
        item("Quit Notch", #selector(quit))
        pop(m)
    }

    private func popOutputs() {
        let m = NSMenu(), now = Output.current
        m.addItem(.sectionHeader(title: "Play Sound On"))
        for d in Output.devices {
            let i = NSMenuItem(title: d.name, action: #selector(pickOutput), keyEquivalent: "")
            i.target = self
            i.tag = Int(d.id)
            i.state = d.id == now ? .on : .off
            m.addItem(i)
        }
        m.addItem(.separator())
        let more = NSMenuItem(title: "More AirPlay Devices…", action: #selector(moreOutputs), keyEquivalent: "")
        more.target = self
        m.addItem(more)
        pop(m)
    }
    @objc private func pickOutput(_ i: NSMenuItem) { if !Output.select(AudioObjectID(i.tag)) { NSSound.beep() } }
    @objc private func moreOutputs() { Output.openSettings() }

    private func pop(_ m: NSMenu) {
        menuOpen = true
        m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        menuOpen = false
    }
    @objc private func flipFocus() {
        chrome.focus.toggle()
        UserDefaults.standard.set(chrome.focus, forKey: "focusMode")
    }
    private func flipCaptions() {
        captions.enabled.toggle()
        state.captionsOn = captions.enabled
        UserDefaults.standard.set(captions.enabled, forKey: "captions")
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func flipLogin() {
        let s = SMAppService.mainApp
        do { if s.status == .enabled { try s.unregister() } else { try s.register() } } catch { NSSound.beep() }
    }
}

#if SELFTEST
runSelfTest()
#else
// Chrome starts the relay with the extension's origin as an argument.
if CommandLine.arguments.dropFirst().contains(where: { $0.hasPrefix("chrome-extension://") }) { ChromeSource.relay() }
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
#endif
