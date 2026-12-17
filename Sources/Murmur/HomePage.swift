import SwiftUI

/// Greeting, a few numbers about your dictation, and everything you've dictated, by day.
struct HomePage: View {
    @ObservedObject var history: HistoryStore
    let shortcut: String
    @State private var query = ""

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Good morning"
        case 12..<17: "Good afternoon"
        default: "Good evening"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageHeader(title: greeting, subtitle: "Hold \(shortcut) anywhere and talk. Murmur types it for you, entirely on this Mac.")
                StatsRow(entries: history.entries)
                HStack {
                    Text("History").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    SearchField(text: $query, prompt: "Search dictations")
                        .frame(width: 240)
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

private struct StatsRow: View {
    let entries: [HistoryEntry]

    private var words: Int { entries.reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count } }
    private var speakingMinutes: Double { entries.reduce(0) { $0 + $1.seconds } / 60 }
    /// Typing at 40 words a minute versus speaking.
    private var minutesSaved: Double { max(0, Double(words) / 40 - speakingMinutes) }
    private var streak: Int {
        let days = Set(entries.map { Calendar.current.startOfDay(for: $0.date) })
        var day = Calendar.current.startOfDay(for: Date())
        if !days.contains(day) { day = Calendar.current.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) {
            count += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    var body: some View {
        HStack(spacing: 12) {
            Stat(value: words.formatted(), label: "words dictated", symbol: "text.word.spacing")
            Stat(value: speakingMinutes > 0.2 ? "\(Int(Double(words) / speakingMinutes))" : "–", label: "words a minute", symbol: "speedometer")
            Stat(value: Self.duration(minutesSaved), label: "saved vs typing", symbol: "clock.arrow.circlepath")
            Stat(value: "\(streak)", label: streak == 1 ? "day streak" : "days streak", symbol: "flame")
        }
    }

    static func duration(_ minutes: Double) -> String {
        minutes < 60 ? "\(Int(minutes))m" : String(format: "%dh %02dm", Int(minutes) / 60, Int(minutes) % 60)
    }
}

private struct Stat: View {
    let value: String
    let label: String
    let symbol: String

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(Color.murmurIndigo)
                Text(value).font(.system(size: 24, weight: .semibold).monospacedDigit()).tracking(-0.5)
                Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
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
                            .buttonStyle(.plain).foregroundStyle(Color.murmurIndigo)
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
