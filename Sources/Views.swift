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
                // Always there (the whole card is hidden at rest), so it grows and shrinks with the card
                // instead of fading in after the black.
                if let art = player.glow { Glow(image: art) }
                if open, let t = player.track {
                    PlayerView(player: player, track: t, captionsOn: state.captionsOn, showOutputs: state.manyOutputs ? { state.showOutputs?() } : nil,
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
    /// nil when there is only one output, so there is nothing to choose.
    let showOutputs: (() -> Void)?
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
            }
            if track.duration > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let pos = scrub ?? track.position(at: max(ctx.date, Date()))
                    HStack(spacing: 8) {
                        time(pos)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.2))
                                Capsule().fill(Color(nsColor: player.tint)).frame(width: g.size.width * min(pos / track.duration, 1))
                            }
                            .frame(height: 4).frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0)
                                .onChanged { scrub = min(max($0.location.x / g.size.width, 0), 1) * track.duration }
                                .onEnded { _ in if let s = scrub { player.seek(to: s) }; scrub = nil })
                        }
                        // Captions on/off: a small badge floating just above the end of the bar, so nothing moves
                        // when a video has no captions.
                        .overlay(alignment: .topTrailing) {
                            if player.hasCaptions { CCButton(on: captionsOn, action: toggleCaptions).offset(x: 4, y: -19) }
                        }
                        time(track.duration)
                    }
                }
                .frame(height: 16)
            }
            let byLine = captionsOn && player.stepsByLine
            // Playback in the middle; where the sound goes at the right edge.
            // The two sides take equal room, so the middle never moves whichever buttons show.
            HStack(spacing: 12) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                HStack(spacing: 10) {
                    // Like the keyboard's F7/F9: previous/next track, or previous/next line while captions show.
                    IconButton(icon: "backward.fill", label: byLine ? "Previous line" : "Previous track", size: 15) {
                        player.step(forward: false, byLine: captionsOn)
                    }
                    IconButton(icon: track.playing ? "pause.fill" : "play.fill", label: track.playing ? "Pause" : "Play", size: 22) { player.send("toggle") }
                    IconButton(icon: "forward.fill", label: byLine ? "Next line" : "Next track", size: 15) {
                        player.step(forward: true, byLine: captionsOn)
                    }
                }
                .fixedSize()
                HStack(spacing: 0) {
                    // No bar (a live stream): the captions badge goes here instead.
                    if player.hasCaptions && track.duration <= 0 { CCButton(on: captionsOn, action: toggleCaptions) }
                    if let showOutputs { IconButton(icon: "airplayaudio", label: "Choose where to play", size: 16, action: showOutputs) }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, -7)
            // The buttons' tap areas are taller than their icons: pull the row up so the icons sit as far below
            // the bar as the artwork sits above it.
            .padding(.top, -10)
        }
        .padding(.horizontal, 20).frame(maxHeight: .infinity)
    }

    private func time(_ s: Double) -> some View {
        let n = Int(s)
        return Text(n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60) : String(format: "%d:%02d", n / 60, n % 60))
            .font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.6))
    }
}

/// The open card's background: the artwork's colors (see Player.glow) spread across the card,
/// kept dark enough for white text and buttons.
struct Glow: View {
    let image: NSImage
    var body: some View {
        Image(nsImage: image).resizable().interpolation(.high)
            .saturation(1.2)
            .opacity(0.55)
            .overlay(LinearGradient(colors: [.black.opacity(0.1), .black.opacity(0.5)], startPoint: .top, endPoint: .bottom))
            .frame(width: NotchState.card.width, height: NotchState.card.height)
            .allowsHitTesting(false)
            .id(ObjectIdentifier(image))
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

/// A small square [CC] badge, like YouTube's: filled while the captions above the Dock show, outlined when off.
struct CCButton: View {
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text("CC").font(.system(size: 9, weight: .heavy)).tracking(0.3)
                .foregroundStyle(on ? .black : .white.opacity(0.6))
                .frame(width: 22, height: 15)
                .background(RoundedRectangle(cornerRadius: 3.5).fill(on ? .white.opacity(0.85) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 3.5).strokeBorder(.white.opacity(on ? 0 : 0.6), lineWidth: 1.2))
                .frame(width: 30, height: 20).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(on ? "Hide captions above the Dock" : "Show captions above the Dock")
        .accessibilityLabel(on ? "Hide captions above the Dock" : "Show captions above the Dock")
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
