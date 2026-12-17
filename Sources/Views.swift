import SwiftUI

struct RootView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var player: Player
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let open = state.open
        let size = state.size
        // At rest the card sits exactly behind the notch; when opened it slides down and detaches.
        let card = UnevenRoundedRectangle(topLeadingRadius: open ? 30 : 0, bottomLeadingRadius: open ? 30 : 10,
                                          bottomTrailingRadius: open ? 30 : 10, topTrailingRadius: open ? 30 : 0,
                                          style: .continuous)
        ZStack(alignment: .top) {
            ZStack {
                card.fill(.black)
                if open, let t = player.track {
                    PlayerView(player: player, track: t, captionsOn: state.captionsOn, showOutputs: { state.showOutputs?() },
                               toggleCaptions: { state.toggleCaptions?() })
                        .frame(width: size.width, height: size.height)
                        .transition(.opacity)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(card)
            .overlay(card.strokeBorder(.white.opacity(open ? 0.12 : 0), lineWidth: 1))
            .shadow(color: .black.opacity(open ? 0.35 : 0), radius: 10, y: 4)
            .opacity(open ? 1 : 0)
            .offset(y: state.cardTop)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.76), value: open)
        .environment(\.colorScheme, .dark)
    }
}

struct PlayerView: View {
    @ObservedObject var player: Player
    let track: Track
    let captionsOn: Bool
    let showOutputs: () -> Void
    let toggleCaptions: () -> Void
    @State private var scrub: Double?

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Button { player.reveal() } label: {
                    HStack(spacing: 14) {
                        Artwork(image: player.artwork, size: 56, radius: 12)
                        TrackText(track: track)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(player.fromTab ? "Go to tab" : "Open app")
                Bars(color: player.tint, playing: track.playing).frame(width: 20, height: 16)
            }
            if track.duration > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let pos = scrub ?? track.position(at: max(ctx.date, Date()))
                    HStack(spacing: 8) {
                        time(pos)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.2))
                                Capsule().fill(.white).frame(width: g.size.width * min(pos / track.duration, 1))
                            }
                            .frame(height: 4).frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { scrub = min(max($0.location.x / g.size.width, 0), 1) * track.duration }
                                .onEnded { _ in if let s = scrub { player.seek(to: s) }; scrub = nil })
                        }
                        time(track.duration)
                    }
                }
                .frame(height: 16)
            }
            HStack(spacing: 18) {
                if track.canPrev { IconButton(icon: "backward.end.fill", label: "Previous", size: 14) { player.send("prev") } }
                if track.duration > 0 { IconButton(icon: "gobackward.10", label: "Back 10 seconds", size: 17) { player.skip(-10) } }
                IconButton(icon: track.playing ? "pause.fill" : "play.fill", label: track.playing ? "Pause" : "Play", size: 22) { player.send("toggle") }
                if track.duration > 0 { IconButton(icon: "goforward.10", label: "Forward 10 seconds", size: 17) { player.skip(10) } }
                if track.canNext { IconButton(icon: "forward.end.fill", label: "Next", size: 14) { player.send("next") } }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if player.hasCaptions {
                    IconButton(icon: captionsOn ? "captions.bubble.fill" : "captions.bubble",
                               label: captionsOn ? "Hide captions above the Dock" : "Show captions above the Dock",
                               size: 16, action: toggleCaptions)
                        .opacity(captionsOn ? 1 : 0.6).padding(.leading, -7)
                }
            }
            .overlay(alignment: .trailing) {
                IconButton(icon: "airplayaudio", label: "Choose where to play", size: 16, action: showOutputs).padding(.trailing, -7)
            }
        }
        .padding(.horizontal, 20).frame(maxHeight: .infinity)
    }

    private func time(_ s: Double) -> some View {
        let n = Int(s)
        return Text(n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60))
            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
    }
}

/// Decorative sound bars (not real audio analysis), animated by Core Animation. They rest while paused.
struct Bars: NSViewRepresentable {
    let color: NSColor
    let playing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ v: BarsView, context: Context) { v.update(color: color, moving: playing && !reduceMotion) }

    final class BarsView: NSView {
        private let bars = (0..<5).map { _ in CALayer() }
        private var moving = false
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for (i, b) in bars.enumerated() {
                b.cornerRadius = 1.25
                b.frame = .init(x: CGFloat(i) * 4.25, y: 0, width: 2.5, height: 16)
                b.transform = CATransform3DMakeScale(1, 0.25, 1)
                layer?.addSublayer(b)
            }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); animate() }
        func update(color: NSColor, moving: Bool) {
            bars.forEach { $0.backgroundColor = color.cgColor }
            self.moving = moving
            animate()
        }
        private func animate() {
            for (i, b) in bars.enumerated() {
                if !moving || window == nil { b.removeAllAnimations(); continue }
                guard b.animation(forKey: "wave") == nil else { continue }
                let a = CABasicAnimation(keyPath: "transform.scale.y")
                a.fromValue = 0.25
                a.toValue = 1
                a.duration = [0.55, 0.4, 0.7, 0.48, 0.62][i]
                a.autoreverses = true
                a.repeatCount = .infinity
                a.timingFunction = .init(name: .easeInEaseOut)
                a.preferredFrameRateRange = .init(minimum: 10, maximum: 30, preferred: 20)
                b.add(a, forKey: "wave")
            }
        }
    }
}

struct Artwork: View {
    let image: NSImage?
    let size: CGFloat, radius: CGFloat
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
            else {
                Rectangle().fill(.white.opacity(0.15))
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.45)).foregroundStyle(.white.opacity(0.7)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius))
    }
}

struct TrackText: View {
    let track: Track?
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Marquee(text: track?.title ?? "", font: .systemFont(ofSize: 15, weight: .semibold), opacity: 1)
            Marquee(text: track?.artist ?? "", font: .systemFont(ofSize: 12), opacity: 0.6)
        }
    }
}

/// Text too long for its frame scrolls back and forth, pausing at each end; text that fits stays still.
struct Marquee: View {
    let text: String
    let font: NSFont
    let opacity: Double
    @State private var start = Date()

    static func offset(at t: Double, overflow: Double, speed: Double = 30, pause: Double = 1.5) -> Double {
        guard overflow > 0 else { return 0 }
        let run = overflow / speed
        let p = max(t, 0).truncatingRemainder(dividingBy: 2 * (run + pause))
        if p < pause { return 0 }
        if p < pause + run { return (p - pause) * speed }
        if p < 2 * pause + run { return overflow }
        return overflow - (p - 2 * pause - run) * speed
    }

    var body: some View {
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
        GeometryReader { g in
            let overflow = width - g.size.width
            if overflow > 0 {
                TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                    label.offset(x: -Self.offset(at: ctx.date.timeIntervalSince(start), overflow: overflow))
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .leading)
                .clipped()
            } else {
                label.frame(height: g.size.height)
            }
        }
        .frame(height: ceil(font.ascender - font.descender) + 3)
        .onChange(of: text) { start = Date() }
        .accessibilityElement().accessibilityLabel(text)
    }

    private var label: some View {
        Text(text).font(Font(font)).foregroundStyle(.white.opacity(opacity)).lineLimit(1).fixedSize()
    }
}

struct IconButton: View {
    let icon: String, label: String
    var size: CGFloat = 12
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: .medium))
                .frame(width: size + 14, height: size + 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
        .help(label).accessibilityLabel(label)
    }
}
