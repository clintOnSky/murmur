import AppKit
import SwiftUI

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var app: String?
    var raw: String
    var text: String
    var seconds: Double
    var cleaned: Bool
    /// Seconds from letting go of Fn to the text being typed.
    var latency: Double? = nil
}

/// Every dictation is saved locally, so nothing is lost if a paste lands in the wrong place.
/// Stored in ~/Library/Application Support/Murmur/history.json (newest first, last 2,000).
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    private let url = Settings.folder.appendingPathComponent("history.json")
    private let limit = 2000

    init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url), let saved = try? decoder.decode([HistoryEntry].self, from: data) {
            entries = saved
        }
    }

    func add(_ entry: HistoryEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    func remove(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func clear() { entries.removeAll(); save() }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted
        let snapshot = entries
        DispatchQueue.global(qos: .utility).async { [url] in
            if let data = try? encoder.encode(snapshot) { try? data.write(to: url, options: .atomic) }
        }
    }
}

struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @State private var query = ""
    @State private var showRaw: UUID?

    private var filtered: [HistoryEntry] {
        query.isEmpty ? store.entries : store.entries.filter {
            $0.text.localizedCaseInsensitiveContains(query) || ($0.app ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search dictations", text: $query).textFieldStyle(.plain)
                Text("\(store.entries.count) saved").foregroundStyle(.secondary).font(.caption)
            }
            .padding(10)
            Divider()
            if filtered.isEmpty {
                ContentUnavailableView(store.entries.isEmpty ? "No dictations yet" : "No matches",
                                       systemImage: "waveform",
                                       description: Text(store.entries.isEmpty ? "Hold Fn and talk. Your dictations show up here." : ""))
            } else {
                List(filtered) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(entry.date, format: .dateTime.month().day().hour().minute())
                            if let app = entry.app { Text("· \(app)") }
                            if entry.cleaned { Text("· cleaned up") }
                            if let latency = entry.latency { Text("· typed in \(latency, specifier: "%.1f") s") }
                            Spacer()
                            Button("Copy") { Paster.copy(entry.text) }.buttonStyle(.borderless)
                            Button {
                                store.remove(entry)
                            } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        Text(entry.text).textSelection(.enabled)
                        if entry.cleaned, entry.raw != entry.text {
                            DisclosureGroup("What you said", isExpanded: Binding(
                                get: { showRaw == entry.id }, set: { showRaw = $0 ? entry.id : nil })) {
                                Text(entry.raw).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(minWidth: 460, minHeight: 380)
    }
}
