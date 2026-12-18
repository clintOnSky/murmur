import AppKit
import SwiftUI

/// A small card in the top-right corner, for meeting prompts: "take notes?", "call ended?",
/// "notes ready". It never steals focus from the call, and goes away by itself.
final class CardModel: ObservableObject {
    struct Action { let title: String; let primary: Bool; let run: () -> Void }
    @Published var symbol = "waveform"
    @Published var title = ""
    @Published var detail = ""
    @Published var actions: [Action] = []
    /// Seconds left before the card acts on its own (shown as a countdown), or nil.
    @Published var countdown: Int?
}

private struct CardView: View {
    @ObservedObject var model: CardModel
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.23, green: 0.25, blue: 0.56), Color(red: 0.07, green: 0.08, blue: 0.19)],
                                         startPoint: .top, endPoint: .bottom))
                Image(systemName: model.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.title).font(.system(size: 13, weight: .semibold))
                if !model.detail.isEmpty {
                    Text(model.detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    ForEach(model.actions.indices, id: \.self) { i in
                        let action = model.actions[i]
                        Button {
                            close(); action.run()
                        } label: {
                            Text(action.title)
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .foregroundStyle(action.primary ? .white : .primary)
                                .background(Capsule().fill(action.primary ? Color.accentColor : Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                    if let countdown = model.countdown {
                        Text("\(countdown)s").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 5)
            }
            Spacer(minLength: 0)
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.18), radius: 18, y: 6)
        .padding(20) // room for the shadow
    }
}

final class CardController {
    let model = CardModel()
    private var panel: NSPanel!
    private var timer: Timer?
    private var onTimeout: (() -> Void)?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: CardView(model: model) { [weak self] in self?.hide() })
    }

    /// Shows a card. After `seconds`, it hides and runs `timeout` (if given).
    func show(symbol: String, title: String, detail: String, actions: [CardModel.Action],
              seconds: Int, showCountdown: Bool = false, timeout: (() -> Void)? = nil) {
        timer?.invalidate()
        model.symbol = symbol
        model.title = title
        model.detail = detail
        model.actions = actions
        model.countdown = showCountdown ? seconds : nil
        onTimeout = timeout

        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView!.fittingSize
        // The screen you're working on (where the pointer is), not always the main display.
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main {
            let f = screen.visibleFrame
            panel.setFrame(NSRect(x: f.maxX - size.width, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()

        var left = seconds
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            left -= 1
            if self.model.countdown != nil { self.model.countdown = left }
            if left <= 0 {
                let timeout = self.onTimeout
                self.hide()
                timeout?()
            }
        }
    }

    func hide() {
        timer?.invalidate()
        timer = nil
        onTimeout = nil
        panel.orderOut(nil)
    }
}
