import AppKit
import SwiftUI

/// Murmur's window: a sidebar with Home, Meetings, Dictionary, Styles and Settings.
/// While it's open Murmur shows in the Dock and ⌘-Tab; when it closes, it's a menu bar app again.
final class MainWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let state: AppState

    init(state: AppState) { self.state = state }

    func show(_ page: AppState.Page? = nil) {
        if let page { state.page = page }
        state.refreshModels()
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Murmur"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 820, height: 560)
            window.contentView = NSHostingView(rootView: MainView().environmentObject(state))
            window.center()
            window.setFrameAutosaveName("MurmurMain")
            window.delegate = self
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

struct MainView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationSplitView {
            Sidebar(recorder: state.recorder)
                .navigationSplitViewColumnWidth(min: 200, ideal: 214, max: 260)
        } detail: {
            Group {
                switch state.page {
                case .home: HomePage(history: state.history, shortcut: state.settings.shortcut.display)
                case .meetings: MeetingsPage(store: state.meetings, recorder: state.recorder)
                case .dictionary: DictionaryPage()
                case .styles: StylesPage()
                case .settings: SettingsPage()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
        }
        .tint(.murmurIndigo)
    }
}

private struct Sidebar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var recorder: MeetingRecorder

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                MurmurMark().frame(width: 26, height: 26)
                Text("Murmur").font(.system(size: 16, weight: .semibold)).tracking(-0.2)
            }
            .padding(.horizontal, 16)
            .padding(.top, 44)
            .padding(.bottom, 14)

            List(selection: Binding(get: { state.page }, set: { if let p = $0 { state.page = p } })) {
                ForEach(AppState.Page.allCases) { page in
                    Label {
                        HStack {
                            Text(page.title)
                            if page == .meetings, recorder.isRecording {
                                Spacer()
                                Circle().fill(Color.red).frame(width: 7, height: 7)
                            }
                        }
                    } icon: {
                        Image(systemName: page.symbol)
                    }
                    .tag(page)
                }
            }
            .listStyle(.sidebar)
            .scrollDisabled(true)

            Spacer()
            StatusChip()
                .padding(12)
        }
    }
}

/// The app glyph (waveform turning into a text cursor), drawn small for the sidebar.
struct MurmurMark: View {
    var body: some View {
        GeometryReader { g in
            let s = g.size.width / 1024
            ZStack {
                RoundedRectangle(cornerRadius: 230 * s, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.23, green: 0.25, blue: 0.56), Color(red: 0.06, green: 0.07, blue: 0.19)],
                                         startPoint: .top, endPoint: .bottom))
                ForEach(Array([(382.0, 160.0), (470.0, 320.0), (558.0, 220.0)].enumerated()), id: \.offset) { _, bar in
                    Capsule().fill(.white)
                        .frame(width: 60 * s * 1.25, height: bar.1 * s * 1.25)
                        .position(x: (512 + (bar.0 - 518) * 1.25) * s, y: 512 * s)
                }
                Capsule().fill(Color.murmurAmber)
                    .frame(width: 34 * s * 1.25, height: 440 * s * 1.25)
                    .position(x: (512 + (654 - 518) * 1.25) * s, y: 512 * s)
            }
        }
    }
}

private struct StatusChip: View {
    @EnvironmentObject var state: AppState
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(state.status.hasPrefix("Ready") ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
                .padding(.top, 4)
            Text(state.status)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Shared pieces

/// Page title with an optional line under it, used at the top of every page.
struct PageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 26, weight: .semibold)).tracking(-0.5)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            Spacer()
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String = "") {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A rounded panel that groups related content.
struct Card<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
    }
}

/// Small icon button that's quiet until hovered.
struct HoverIconButton: View {
    let symbol: String
    let help: String
    var role: ButtonRole?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(role: role, action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 24)
                .foregroundStyle(role == .destructive && hovered ? Color.red : Color.secondary)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovered ? 0.08 : 0)))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovered = $0 }
    }
}

/// Lays children out left to right, wrapping onto new lines (for word chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? rows.width, height: rows.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = arrange(width: bounds.width, subviews)
        for (i, point) in rows.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], width: CGFloat, height: CGFloat) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (points, widest, y + rowHeight)
    }
}
