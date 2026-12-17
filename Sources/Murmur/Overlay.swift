import AppKit
import SwiftUI

/// The small floating pill at the bottom of the screen while you dictate.
/// It never takes focus, so the app you're typing into keeps it.
final class OverlayModel: ObservableObject {
    enum Phase { case hidden, listening, working, message(String) }
    @Published var phase: Phase = .hidden
    @Published var level: Float = 0
}

private struct OverlayView: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        HStack(spacing: 8) {
            switch model.phase {
            case .listening:
                Circle().fill(.red).frame(width: 8, height: 8)
                Bars(level: model.level)
            case .working:
                ProgressView().controlSize(.small).tint(.white)
                Text("Transcribing").foregroundStyle(.white)
            case .message(let text):
                Text(text).foregroundStyle(.white).lineLimit(2)
            case .hidden:
                EmptyView()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 14)
        .frame(height: 32)
        .background(Capsule().fill(.black.opacity(0.82)))
        .overlay(Capsule().stroke(.white.opacity(0.15)))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Bars: View {
    var level: Float
    private let weights: [Float] = [0.5, 0.8, 1, 0.7, 0.9, 0.6, 0.4]
    var body: some View {
        HStack(spacing: 3) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule().fill(.white)
                    .frame(width: 3, height: CGFloat(4 + 14 * min(1, level * weights[i])))
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

final class OverlayController {
    let model = OverlayModel()
    private let panel: NSPanel
    private var hideWork: DispatchWorkItem?
    private var meter: Timer?

    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 44),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: OverlayView(model: model))
    }

    func show(_ phase: OverlayModel.Phase, levelSource: (() -> Float)? = nil, hideAfter: Double? = nil) {
        hideWork?.cancel()
        meter?.invalidate()
        model.phase = phase
        if let levelSource {
            meter = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.model.level = levelSource()
            }
        }
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + 24))
        }
        panel.orderFrontRegardless()
        if let hideAfter {
            let work = DispatchWorkItem { [weak self] in self?.hide() }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + hideAfter, execute: work)
        }
    }

    func hide() {
        meter?.invalidate()
        meter = nil
        model.phase = .hidden
        panel.orderOut(nil)
    }
}
