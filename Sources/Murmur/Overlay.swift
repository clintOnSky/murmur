import AppKit
import SwiftUI

/// The floating bar at the bottom of the screen while you dictate. With live preview on, it grows
/// upward into a caption card showing what Apple's recognizer hears as you talk. It never takes
/// focus, so the app you're typing into keeps it.
final class OverlayModel: ObservableObject {
    enum Phase: Equatable { case hidden, listening, working, message(String) }
    @Published var phase: Phase = .hidden
    /// On screen (drives the enter/exit animation; the panel itself is ordered out after it).
    @Published var visible = false
    /// Live preview: words the recognizer has settled, and its current guess at the words after them.
    @Published var settled: [String] = []
    @Published var guess: [String] = []
    /// Kept apart so the level's 20 updates a second only redraw the bars.
    let meter = LevelMeter()
}

final class LevelMeter: ObservableObject {
    /// Recent loudness, oldest first, one per update.
    @Published var history = [Float](repeating: 0, count: 9)
    func push(_ level: Float) {
        history.removeFirst()
        history.append(level)
    }
    func reset() { history = history.map { _ in 0 } }
}

// MARK: - Look

private enum Metrics {
    static let barHeight: CGFloat = 32
    static let cardWidth: CGFloat = 420
    static let inset: CGFloat = 16
    static let fontSize: CGFloat = 15
    static let lineHeight: CGFloat = 21
    static let maxLines: CGFloat = 3
    static let fade: CGFloat = 16          // older lines fade out over this much at the top
    static let shadowRoom: CGFloat = 28    // transparent margin in the panel for the shadow
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var showsCaption: Bool {
        guard model.phase == .listening || model.phase == .working else { return false }
        return !(model.settled.isEmpty && model.guess.isEmpty)
    }

    /// Critically damped: settles without bouncing. A fade instead when Reduce Motion is on.
    private var spring: Animation { reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 1) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: showsCaption ? 18 : Metrics.barHeight / 2, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if showsCaption {
                Caption(settled: model.settled, guess: model.guess, finished: model.phase == .working, reduceMotion: reduceMotion)
                    .padding(.horizontal, Metrics.inset)
                    .padding(.top, 13)
                    .transition(.opacity)
            }
            StatusRow(phase: model.phase, meter: model.meter, expanded: showsCaption)
                .padding(.horizontal, showsCaption ? Metrics.inset : 14)
                .frame(height: Metrics.barHeight)
        }
        .frame(width: showsCaption ? Metrics.cardWidth : nil, alignment: .leading)
        .background { Surface(solid: reduceTransparency) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(reduceTransparency ? 0.25 : 0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.28), radius: 16, y: 6)
        .scaleEffect(model.visible || reduceMotion ? 1 : 0.94, anchor: .bottom)
        .opacity(model.visible ? 1 : 0)
        .animation(spring, value: showsCaption)
        .animation(spring, value: model.phase)
        .animation(spring, value: model.visible)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Metrics.shadowRoom)
        .environment(\.colorScheme, .dark)
    }
}

/// Dark frosted glass, so text stays readable over anything. Solid with Reduce Transparency.
private struct Surface: View {
    var solid: Bool
    var body: some View {
        if solid {
            Color(white: 0.11)
        } else {
            VisualEffect().overlay(Color.black.opacity(0.5))
        }
    }
}

private struct VisualEffect: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

// MARK: - Status row

private struct StatusRow: View {
    let phase: OverlayModel.Phase
    let meter: LevelMeter
    let expanded: Bool

    var body: some View {
        HStack(spacing: 9) {
            switch phase {
            case .listening:
                Circle().fill(Color(nsColor: .systemRed)).frame(width: 7, height: 7)
                Wave(meter: meter)
                if expanded {
                    Spacer(minLength: 0)
                    Label("Listening")
                }
            case .working:
                ProgressView().controlSize(.mini).tint(.white)
                if expanded {
                    Spacer(minLength: 0)
                    Label("Cleaning up")
                } else {
                    Text("Transcribing").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                }
            case .message(let text):
                Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(2)
            case .hidden:
                EmptyView()
            }
        }
    }

    private func Label(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .tracking(0.2)
            .foregroundStyle(.white.opacity(0.5))
            .transition(.opacity)
    }
}

/// Loudness over the last half second, newest on the right, so the bars travel like speech does.
private struct Wave: View {
    @ObservedObject var meter: LevelMeter
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(meter.history.indices, id: \.self) { i in
                Capsule()
                    .fill(.white.opacity(0.92))
                    .frame(width: 2.5, height: 3 + 13 * CGFloat(meter.history[i]))
            }
        }
        .frame(height: 16)
        .animation(.easeOut(duration: 0.1), value: meter.history)
    }
}

// MARK: - Caption

private struct Caption: View {
    let settled: [String]
    let guess: [String]
    let finished: Bool
    let reduceMotion: Bool
    @State private var height: CGFloat = Metrics.lineHeight

    private var words: [String] { settled + guess }
    private var maxHeight: CGFloat { Metrics.lineHeight * Metrics.maxLines }
    private var overflowing: Bool { height > maxHeight + 1 }

    var body: some View {
        WordFlow(spacing: 4, lineHeight: Metrics.lineHeight) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word)
                    // Settled words are solid; the guess is dimmer until Apple is sure of it.
                    .foregroundStyle(.white.opacity(index < settled.count || finished ? 0.95 : 0.55))
                    .transition(reduceMotion ? .opacity : .wordIn)
            }
        }
        .font(.system(size: Metrics.fontSize, weight: .regular))
        .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
        .onPreferenceChange(HeightKey.self) { height = $0 }
        // Newest line at the bottom; older ones slide up and fade out under the top edge.
        .frame(height: min(height, maxHeight), alignment: .bottom)
        .clipped()
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(overflowing ? 0 : 1), .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: Metrics.fade)
                Color.black
            }
        }
        .opacity(finished ? 0.7 : 1)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.32, dampingFraction: 1), value: words)
        .animation(.easeOut(duration: 0.2), value: finished)
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Words left to right, wrapping onto new lines of a fixed height.
private struct WordFlow: Layout {
    var spacing: CGFloat
    var lineHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (Metrics.cardWidth - 2 * Metrics.inset)
        return CGSize(width: width, height: CGFloat(positions(width: width, subviews: subviews).lines) * lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = positions(width: bounds.width, subviews: subviews)
        for (subview, point) in zip(subviews, layout.points) {
            let size = subview.sizeThatFits(.unspecified)
            subview.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y + (lineHeight - size.height) / 2),
                          proposal: .unspecified)
        }
    }

    private func positions(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], lines: Int) {
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var line = 0
        for subview in subviews {
            let w = subview.sizeThatFits(.unspecified).width
            if x > 0, x + w > width {
                x = 0
                line += 1
            }
            points.append(CGPoint(x: x, y: CGFloat(line) * lineHeight))
            x += w + spacing
        }
        return (points, subviews.isEmpty ? 1 : line + 1)
    }
}

/// A new word arrives: fades in from a soft blur, rising a couple of points.
private struct WordIn: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.opacity(active ? 0 : 1).blur(radius: active ? 4 : 0).offset(y: active ? 3 : 0)
    }
}

private extension AnyTransition {
    static var wordIn: AnyTransition { .modifier(active: WordIn(active: true), identity: WordIn(active: false)) }
}

// MARK: - Window

final class OverlayController {
    let model = OverlayModel()
    private let panel: NSPanel
    /// For screenshots of the bar in tests.
    var windowNumber: Int { panel.windowNumber }
    private var hideWork: DispatchWorkItem?
    private var meter: Timer?

    init() {
        let size = NSSize(width: Metrics.cardWidth + 2 * Metrics.shadowRoom,
                          height: Metrics.lineHeight * Metrics.maxLines + 13 + Metrics.barHeight + 2 * Metrics.shadowRoom)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let host = NSHostingView(rootView: OverlayView(model: model))
        host.sizingOptions = []
        panel.contentView = host
    }

    func show(_ phase: OverlayModel.Phase, levelSource: (() -> Float)? = nil, hideAfter: Double? = nil) {
        hideWork?.cancel()
        meter?.invalidate()
        meter = nil
        if phase == .listening {
            model.settled = []
            model.guess = []
            model.meter.reset()
        }
        model.phase = phase
        if let levelSource {
            meter = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.model.meter.push(levelSource())
            }
        }
        if !panel.isVisible {
            if let screen = NSScreen.main {
                let f = screen.visibleFrame
                // The bar's bottom edge sits 24 pt above the Dock, as before.
                panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 24 - Metrics.shadowRoom))
            }
            model.visible = false
            panel.orderFrontRegardless()
        }
        // Next turn of the run loop, so SwiftUI animates from the hidden state.
        DispatchQueue.main.async { self.model.visible = true }
        if let hideAfter {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
        }
    }

    /// Live preview: what the recognizer has heard so far.
    func showLive(settled: String, guess: String) {
        guard model.phase == .listening else { return }
        let settledWords = settled.split(whereSeparator: \.isWhitespace).map(String.init)
        let guessWords = guess.split(whereSeparator: \.isWhitespace).map(String.init)
        if settledWords != model.settled { model.settled = settledWords }
        if guessWords != model.guess { model.guess = guessWords }
    }

    func hide() {
        hideWork?.cancel()
        meter?.invalidate()
        meter = nil
        model.visible = false
        // Let the exit animation play, then take the panel away (unless something showed meanwhile).
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.model.visible else { return }
            self.model.phase = .hidden
            self.model.settled = []
            self.model.guess = []
            self.panel.orderOut(nil)
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
