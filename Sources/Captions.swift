import AppKit
import Combine
import SwiftUI

/// YouTube captions in a click-through box just above the Dock, for reading along.
final class Captions {
    private let panel: NSPanel
    private let model = Model()
    private var bag = Set<AnyCancellable>()
    private var hide: DispatchWorkItem?
    private var timer: Timer?
    private weak var player: Player?
    /// For tests: whether the clock is running.
    var isTicking: Bool { timer != nil }
    private var last: [Player.CaptionLine] = []
    var enabled = true { didSet { last = []; if !enabled { hide?.cancel(); model.lines = [] }; updateTimer() } }

    final class Model: ObservableObject { @Published var lines: [Player.CaptionLine] = [] }

    init(player: Player) {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let host = NSHostingView(rootView: CaptionView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host
        self.player = player
        // Follow the video's clock only while captions can show; nothing runs otherwise.
        player.$track.removeDuplicates { $0?.playing == $1?.playing && $0?.elapsed == $1?.elapsed && $0?.rate == $1?.rate }
            .combineLatest(player.$hasCaptions.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateTimer() }.store(in: &bag)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.place() }
        place()
    }

    private func updateTimer() {
        let run = enabled && player?.hasCaptions == true && player?.track?.playing == true
        timer?.invalidate()
        timer = nil
        guard run else { show([]); return }
        tick()
    }

    /// Shows the captions for now, then sleeps until the next word or line is due. It also wakes once a
    /// second, to catch seeking; a new state from the tab reschedules it at once.
    private func tick() {
        guard let p = player else { return }
        show(p.captionNow())
        let now = Date()
        let due = min(p.nextCaptionChange(after: now) ?? .distantFuture, now.addingTimeInterval(1))
        let t = Timer(fire: max(due, now.addingTimeInterval(0.01)), interval: 0, repeats: false) { [weak self] _ in self?.tick() }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// YouTube blanks the captions between lines; hold the last one a moment so it doesn't flicker.
    private func show(_ text: [Player.CaptionLine]) {
        guard enabled, text != last else { return }
        last = text
        hide?.cancel()
        if !text.isEmpty { model.lines = text; return }
        let w = DispatchWorkItem { [weak self] in self?.model.lines = [] }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    /// Centered on the main screen, a little above the Dock (visibleFrame already leaves the Dock out).
    private func place() {
        guard let s = NSScreen.main ?? NSScreen.screens.first else { return }
        let width = min(760, s.visibleFrame.width * 0.7), height: CGFloat = 120
        panel.setFrame(.init(x: s.visibleFrame.midX - width / 2, y: s.visibleFrame.minY + 12, width: width, height: height), display: true)
        panel.orderFrontRegardless()
    }
}

struct CaptionView: View {
    @ObservedObject var model: Captions.Model
    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if !model.lines.isEmpty {
                Text(Self.typed(model.lines))
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .frame(alignment: .leading)
                    .lineLimit(3)
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    // See-through, with the background blurred so the words stay easy to read.
                    .background(.ultraThinMaterial.opacity(0.9), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.black.opacity(0.45)))
                    .environment(\.colorScheme, .dark)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.15), value: model.lines.isEmpty)
    }

    /// Characters not said yet are laid out but clear, so the box has its final size from the start.
    static func typed(_ lines: [Player.CaptionLine]) -> AttributedString {
        var out = AttributedString()
        for (i, l) in lines.enumerated() {
            if i > 0 { out += AttributedString("\n") }
            var said = AttributedString(String(l.text.prefix(l.shown)))
            said.foregroundColor = .white
            var rest = AttributedString(String(l.text.dropFirst(l.shown)))
            rest.foregroundColor = .clear
            out += said + rest
        }
        return out
    }
}
