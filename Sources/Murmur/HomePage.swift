import SwiftUI

/// Everything you've dictated, by day, with a one-line tally under the title.
struct HomePage: View {
    @ObservedObject var history: HistoryStore
    let shortcut: String
    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeader(title: "History", subtitle: Tally(entries: history.entries).line(shortcut: shortcut)) {
                    SearchField(text: $query, prompt: "Search")
                        .frame(width: 220)
                }
                HistoryList(history: history, query: query, shortcut: shortcut)
            }
            .padding(.horizontal, 32)
            .padding(.top, 36)
            .padding(.bottom, 28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Words dictated, speaking speed, and time saved against typing at 40 words a minute.
private struct Tally {
    let entries: [HistoryEntry]

    func line(shortcut: String) -> String {
        let words = entries.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
        guard words > 0 else { return "Hold \(shortcut) anywhere and talk." }
        let minutes = entries.reduce(0) { $0 + $1.seconds } / 60
        var parts = ["\(words.formatted()) words"]
        if minutes > 0.2 { parts.append("\(Int(Double(words) / minutes)) a minute") }
        let saved = max(0, Double(words) / 40 - minutes)
        if saved >= 1 { parts.append("about \(Self.duration(saved)) saved over typing") }
        return parts.joined(separator: " · ")
    }

    static func duration(_ minutes: Double) -> String {
        minutes < 60 ? "\(Int(minutes)) min" : String(format: "%d h %02d min", Int(minutes) / 60, Int(minutes) % 60)
    }
}

struct SearchField: View {
    @Binding var text: String
    var prompt: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 13))
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

private struct HistoryList: View {
    @ObservedObject var history: HistoryStore
    let query: String
    let shortcut: String

    private var days: [(day: Date, entries: [HistoryEntry])] {
        let matches = query.isEmpty ? history.entries : history.entries.filter {
            $0.text.localizedCaseInsensitiveContains(query) || ($0.app ?? "").localizedCaseInsensitiveContains(query)
        }
        let grouped = Dictionary(grouping: matches) { Calendar.current.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!) }
    }

    var body: some View {
        if days.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: history.entries.isEmpty ? "waveform" : "magnifyingglass")
                    .font(.system(size: 26)).foregroundStyle(.tertiary)
                Text(history.entries.isEmpty ? "Nothing yet. Hold \(shortcut) and say something." : "No dictations match \"\(query)\".")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 50)
        } else {
            LazyVStack(alignment: .leading, spacing: 4, pinnedViews: [.sectionHeaders]) {
                ForEach(days, id: \.day) { day in
                    Section {
                        ForEach(day.entries) { entry in
                            HistoryRow(entry: entry) { history.remove(entry) }
                        }
                    } header: {
                        Text(Self.title(day.day))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .textBackgroundColor))
                    }
                }
            }
        }
    }

    static func title(_ day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry
    let delete: () -> Void
    @State private var hovered = false
    @State private var showRaw = false
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(entry.date, format: .dateTime.hour().minute())
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry.text).font(.system(size: 13)).textSelection(.enabled).lineSpacing(2)
                HStack(spacing: 6) {
                    if let app = entry.app { Text(app) }
                    if entry.cleaned, entry.raw != entry.text {
                        Text("·")
                        Button(showRaw ? "Hide what you said" : "What you said") { showRaw.toggle() }
                            .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                if showRaw {
                    Text(entry.raw).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 2) {
                HoverIconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy") {
                    Paster.copy(entry.text)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                }
                HoverIconButton(symbol: "trash", help: "Delete", role: .destructive, action: delete)
            }
            .opacity(hovered ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(hovered ? 0.04 : 0)))
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }
}
