import AppKit
import SwiftUI

// MARK: - Dictionary

/// Words Whisper should spell your way, and phrases that turn into something else.
struct DictionaryPage: View {
    @EnvironmentObject var state: AppState
    @State private var newWord = ""
    @State private var newPhrase = ""
    @State private var newOutput = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Dictionary", subtitle: "Teach Murmur names, jargon and shortcuts.")

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Words", detail: "Names and terms Murmur should always spell this way.")
                    Card {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 8) {
                                TextField("Add a word or name…", text: $newWord)
                                    .textFieldStyle(.roundedBorder)
                                    .onSubmit(addWord)
                                Button("Add", action: addWord).disabled(newWord.trimmed.isEmpty)
                            }
                            if state.settings.vocabulary.isEmpty {
                                Text("No words yet.").foregroundStyle(.secondary).font(.system(size: 12))
                            } else {
                                FlowLayout(spacing: 6) {
                                    ForEach(state.settings.vocabulary, id: \.self) { word in
                                        WordChip(word: word) { state.settings.vocabulary.removeAll { $0 == word } }
                                    }
                                }
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Replacements", detail: "Say the phrase, Murmur types the result. Use ⏎ for a new line.")
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            HStack(spacing: 8) {
                                TextField("When I say…", text: $newPhrase).textFieldStyle(.roundedBorder)
                                Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                                TextField("Type…", text: $newOutput).textFieldStyle(.roundedBorder).onSubmit(addReplacement)
                                Button("Add", action: addReplacement).disabled(newPhrase.trimmed.isEmpty)
                            }
                            .padding(14)
                            ForEach(state.settings.replacements.keys.sorted(), id: \.self) { phrase in
                                Divider()
                                ReplacementRow(phrase: phrase, output: state.settings.replacements[phrase] ?? "") {
                                    state.settings.replacements[phrase] = nil
                                }
                            }
                        }
                    }
                }
            }
            .padding(32)
            .padding(.top, 8)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func addWord() {
        let word = newWord.trimmed
        guard !word.isEmpty else { return }
        if !state.settings.vocabulary.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) {
            state.settings.vocabulary.append(word)
        }
        newWord = ""
    }

    private func addReplacement() {
        let phrase = newPhrase.trimmed.lowercased()
        guard !phrase.isEmpty else { return }
        state.settings.replacements[phrase] = newOutput.replacingOccurrences(of: "⏎", with: "\n")
        newPhrase = ""
        newOutput = ""
    }
}

private struct WordChip: View {
    let word: String
    let remove: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 5) {
            Text(word).font(.system(size: 13))
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(hovered ? .primary : .tertiary)
            .help("Remove \(word)")
        }
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 5)
        .background(Capsule().fill(Color.murmurIndigo.opacity(hovered ? 0.16 : 0.1)))
        .onHover { hovered = $0 }
    }
}

private struct ReplacementRow: View {
    let phrase: String
    let output: String
    let remove: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Text("“\(phrase)”").font(.system(size: 13))
            Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(.tertiary)
            Text(output.replacingOccurrences(of: "\n", with: "⏎"))
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(.secondary)
            Spacer()
            HoverIconButton(symbol: "trash", help: "Remove", role: .destructive, action: remove)
                .opacity(hovered ? 1 : 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

// MARK: - Styles

/// How text is written in each app: casual in chats, formal in email, untouched in the terminal.
struct StylesPage: View {
    @EnvironmentObject var state: AppState

    private var styleNames: [String] {
        let order = ["casual", "neutral", "formal", "verbatim"]
        return order.filter { state.settings.styles[$0] != nil }
            + state.settings.styles.keys.filter { !order.contains($0) }.sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "Styles", subtitle: "Murmur adjusts tone to the app you're typing in.")

                if !state.settings.useAI {
                    Card {
                        HStack(spacing: 10) {
                            Image(systemName: "info.circle").foregroundStyle(Color.murmurIndigo)
                            Text("Styles are applied by the AI cleanup. Turn it on in Settings › Cleanup.")
                                .font(.system(size: 13))
                            Spacer()
                            Button("Open Settings") { state.page = .settings }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Styles", detail: "Plain instructions for each tone. Edit them to taste.")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 12)], spacing: 12) {
                        ForEach(styleNames, id: \.self) { name in
                            StyleCard(name: name,
                                      isDefault: state.settings.defaultStyle == name,
                                      text: Binding(get: { state.settings.styles[name] ?? "" },
                                                    set: { state.settings.styles[name] = $0 }),
                                      makeDefault: { state.settings.defaultStyle = name })
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        SectionTitle("Apps", detail: "Every other app uses \(state.settings.defaultStyle.capitalized).")
                        Spacer()
                        AddAppMenu()
                    }
                    Card(padding: 0) {
                        VStack(spacing: 0) {
                            ForEach(Array(sortedApps.enumerated()), id: \.element) { index, bundleID in
                                if index > 0 { Divider() }
                                AppStyleRow(bundleID: bundleID, styles: styleNames)
                            }
                        }
                    }
                }
            }
            .padding(32)
            .padding(.top, 8)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sortedApps: [String] {
        state.settings.appStyles.keys.sorted { AppInfo.name($0).localizedCaseInsensitiveCompare(AppInfo.name($1)) == .orderedAscending }
    }
}

private struct StyleCard: View {
    let name: String
    let isDefault: Bool
    @Binding var text: String
    let makeDefault: () -> Void

    private var example: String {
        switch name {
        case "casual": "sounds good, see you at 6"
        case "formal": "Sounds good. I'll see you at 6 p.m."
        case "verbatim": "git push origin main"
        default: "Sounds good, see you at 6."
        }
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(name.capitalized).font(.system(size: 14, weight: .semibold))
                    if isDefault {
                        Text("Default").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.murmurIndigo)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(Color.murmurIndigo.opacity(0.12)))
                    }
                    Spacer()
                    if !isDefault {
                        Button("Make default", action: makeDefault).buttonStyle(.link).font(.system(size: 12))
                    }
                }
                Text(example)
                    .font(.system(size: 13, design: name == "verbatim" ? .monospaced : .default))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
                TextField("Describe this style", text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(2...5)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct AppStyleRow: View {
    @EnvironmentObject var state: AppState
    let bundleID: String
    let styles: [String]
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: AppInfo.icon(bundleID)).resizable().frame(width: 22, height: 22)
                .opacity(AppInfo.installed(bundleID) ? 1 : 0.35)
            Text(AppInfo.name(bundleID)).font(.system(size: 13))
            if !AppInfo.installed(bundleID) {
                Text("not installed").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("", selection: Binding(get: { state.settings.appStyles[bundleID] ?? state.settings.defaultStyle },
                                          set: { state.settings.appStyles[bundleID] = $0 })) {
                ForEach(styles, id: \.self) { Text($0.capitalized).tag($0) }
            }
            .labelsHidden()
            .frame(width: 130)
            HoverIconButton(symbol: "minus.circle", help: "Use the default style", role: .destructive) {
                state.settings.appStyles[bundleID] = nil
            }
            .opacity(hovered ? 1 : 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .onHover { hovered = $0 }
    }
}

private struct AddAppMenu: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Menu {
            let running = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular }
                .compactMap { app -> (String, String)? in
                    guard let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                          state.settings.appStyles[id] == nil else { return nil }
                    return (id, app.localizedName ?? id)
                }
                .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
            if running.isEmpty { Text("No other open apps") }
            ForEach(running, id: \.0) { app in
                Button(app.1) { state.settings.appStyles[app.0] = state.settings.defaultStyle }
            }
            Divider()
            Button("Choose an app…", action: chooseApp)
        } label: {
            Label("Add app", systemImage: "plus")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            state.settings.appStyles[id] = state.settings.defaultStyle
        }
    }
}

/// Names and icons for bundle ids, looked up once.
enum AppInfo {
    private static var names: [String: String] = [:]
    private static var icons: [String: NSImage] = [:]

    private static let known = ["com.google.Chrome": "Google Chrome", "com.googlecode.iterm2": "iTerm", "com.hnc.Discord": "Discord",
                                "net.whatsapp.WhatsApp": "WhatsApp", "com.tinyspeck.slackmacgap": "Slack",
                                "com.microsoft.VSCode": "Visual Studio Code", "com.microsoft.Outlook": "Microsoft Outlook"]

    static func installed(_ id: String) -> Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil }

    static func name(_ id: String) -> String {
        if let cached = names[id] { return cached }
        var name = known[id] ?? id.components(separatedBy: ".").last?.capitalized ?? id
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        names[id] = name
        return name
    }

    static func icon(_ id: String) -> NSImage {
        if let cached = icons[id] { return cached }
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        icons[id] = icon
        return icon
    }
}

// MARK: - Shared

struct SectionTitle: View {
    let title: String
    let detail: String
    init(_ title: String, detail: String = "") { self.title = title; self.detail = detail }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 15, weight: .semibold))
            if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
