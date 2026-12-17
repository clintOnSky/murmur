import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Recorded calls: a list on the left, the selected call's notes and transcript on the right.
struct MeetingsPage: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var store: MeetingStore
    @ObservedObject var recorder: MeetingRecorder

    /// The meeting on the right: the one picked, else the one recording, else the newest.
    private var shownID: UUID? {
        state.selectedMeeting.flatMap { store.meeting($0)?.id } ?? recorder.current ?? store.meetings.first?.id
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Meetings").font(.system(size: 22, weight: .semibold)).tracking(-0.4)
                    Spacer()
                }
                RecordButton(recorder: recorder)
                if store.meetings.isEmpty {
                    Text("Calls you record show up here.").font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(store.meetings) { meeting in
                                MeetingListRow(meeting: meeting, selected: shownID == meeting.id)
                                    .onTapGesture { state.selectedMeeting = meeting.id }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 36)
            .padding(.bottom, 14)
            .frame(width: 270)

            Divider()

            Group {
                if let meeting = store.meeting(shownID) {
                    MeetingDetail(meeting: meeting, store: store, recorder: recorder)
                        .id(meeting.id)
                } else {
                    MeetingsIntro()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct RecordButton: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var recorder: MeetingRecorder

    var body: some View {
        Button {
            recorder.isRecording ? state.stopMeeting?() : state.startMeeting?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: recorder.isRecording ? "stop.fill" : "record.circle")
                if recorder.isRecording, let start = recorder.startedAt {
                    Text("Stop · ")
                    + Text(timerInterval: start...Date.distantFuture, countsDown: false).monospacedDigit()
                } else {
                    Text("Record a meeting")
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(recorder.isRecording ? Color.red : Color.murmurIndigo))
        }
        .buttonStyle(.plain)
    }
}

private struct MeetingListRow: View {
    let meeting: Meeting
    let selected: Bool
    @State private var hovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if meeting.status == .recording { Circle().fill(.red).frame(width: 6, height: 6) }
                Text(meeting.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
            }
            HStack(spacing: 4) {
                Text(meeting.startedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                Text("·")
                Text(Meeting.clock(meeting.duration))
                if meeting.status == .transcribing || meeting.status == .summarizing {
                    Text("·"); Text(meeting.status == .transcribing ? "transcribing" : "writing notes")
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? Color.murmurIndigo.opacity(0.14) : Color.primary.opacity(hovered ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
    }
}

private struct MeetingsIntro: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "person.2.wave.2").font(.system(size: 34)).foregroundStyle(Color.murmurIndigo)
            Text("Notes for your calls").font(.system(size: 20, weight: .semibold))
            Text("""
            When Zoom, Google Meet, Teams, FaceTime or Slack starts using your microphone, Murmur offers to take notes. \
            Nothing joins the call: Murmur listens to your mic (You) and your Mac's sound (Them), \
            transcribes on this Mac, then writes a summary with action items using your local AI model.
            """)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 440)
            Text("Let people know you're taking notes.").font(.system(size: 12)).foregroundStyle(.tertiary)
        }
        .padding(40)
    }
}

private struct MeetingDetail: View {
    @EnvironmentObject var state: AppState
    let meeting: Meeting
    @ObservedObject var store: MeetingStore
    @ObservedObject var recorder: MeetingRecorder
    @State private var tab = 0
    @State private var title = ""
    @State private var notes = ""
    @State private var confirmDelete = false

    private var live: Bool { meeting.status == .recording }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Title", text: $title, onCommit: { store.edit(meeting.id) { $0.title = title } })
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .semibold))
                HStack(spacing: 6) {
                    Text(meeting.startedAt, format: .dateTime.weekday(.wide).month(.wide).day().hour().minute())
                    if let app = meeting.app { Text("·"); Text(app) }
                    Text("·")
                    if live, let start = recorder.startedAt {
                        Text(timerInterval: start...Date.distantFuture, countsDown: false).monospacedDigit()
                    } else {
                        Text(Meeting.clock(meeting.duration))
                    }
                    StatusBadge(status: meeting.status)
                    Spacer()
                    actions
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

                Picker("", selection: $tab) {
                    Text("Notes").tag(0)
                    Text("Transcript").tag(1)
                    Text("My notes").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 300)
                .padding(.top, 4)
            }
            .padding(.horizontal, 28)
            .padding(.top, 36)
            .padding(.bottom, 14)

            Divider()

            switch tab {
            case 0: NotesTab(meeting: meeting, live: live)
            case 1: TranscriptView(meeting: meeting, live: live)
            default:
                TextEditor(text: $notes)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .padding(20)
                    .onChange(of: notes) { _, new in store.edit(meeting.id) { $0.notes = new } }
            }
        }
        .onAppear {
            title = meeting.title
            notes = meeting.notes
            if live { tab = 1 }
        }
        .onChange(of: meeting.title) { _, new in title = new }
        .confirmationDialog("Delete this meeting?", isPresented: $confirmDelete) {
            Button("Delete notes, transcript and audio", role: .destructive) {
                store.delete(meeting.id)
                state.selectedMeeting = nil
            }
        } message: { Text("This can't be undone.") }
    }

    private var actions: some View {
        HStack(spacing: 2) {
            HoverIconButton(symbol: "doc.on.doc", help: "Copy notes and transcript as Markdown") { Paster.copy(meeting.markdown) }
            HoverIconButton(symbol: "square.and.arrow.down", help: "Save as a Markdown file") { export() }
            HoverIconButton(symbol: "folder", help: "Show audio and files in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([meeting.folder])
            }
            if !live {
                HoverIconButton(symbol: "sparkles", help: "Write the notes again") { state.summarize?(meeting.id) }
                HoverIconButton(symbol: "trash", help: "Delete", role: .destructive) { confirmDelete = true }
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = meeting.title.replacingOccurrences(of: "/", with: "-") + ".md"
        if panel.runModal() == .OK, let url = panel.url {
            try? meeting.markdown.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

private struct StatusBadge: View {
    let status: Meeting.Status
    var body: some View {
        let (text, color): (String, Color) = switch status {
        case .recording: ("Recording", .red)
        case .transcribing: ("Transcribing", .orange)
        case .summarizing: ("Writing notes", .murmurIndigo)
        case .failed: ("Problem", .orange)
        case .done: ("", .clear)
        }
        if !text.isEmpty {
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(color.opacity(0.12)))
        }
    }
}

private struct NotesTab: View {
    @EnvironmentObject var state: AppState
    let meeting: Meeting
    let live: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let problem = meeting.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.system(size: 13))
                }
                if !meeting.summary.isEmpty {
                    MarkdownNotes(markdown: meeting.summary)
                    if let model = meeting.summaryModel {
                        Text("Written on this Mac by \(model).").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                } else if live {
                    placeholder("Notes are written when the call ends.", "The transcript fills in as people talk.")
                } else if meeting.status == .transcribing || meeting.status == .summarizing {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(meeting.status == .transcribing ? "Finishing the transcript…" : "Writing notes…").foregroundStyle(.secondary)
                    }
                } else if !state.ollamaRunning || state.models.isEmpty {
                    placeholder("No AI model for notes yet",
                                "Install Ollama and a model (Settings › Meetings) to get a summary and action items. The transcript is ready.")
                } else if !meeting.segments.isEmpty {
                    Button("Write notes") { state.summarize?(meeting.id) }
                }
            }
            .padding(28)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func placeholder(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .medium))
            Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
        }
    }
}

/// Renders the notes' Markdown: headings, bullets and task boxes.
private struct MarkdownNotes: View {
    let markdown: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(markdown.components(separatedBy: "\n").enumerated()), id: \.offset) { _, raw in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") {
                    Text(inline(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.top, 10)
                } else if line.hasPrefix("- [ ]") || line.hasPrefix("- [x]") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: line.hasPrefix("- [x]") ? "checkmark.square" : "square").foregroundStyle(Color.murmurIndigo)
                        Text(inline(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)))
                    }
                } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.secondary)
                        Text(inline(String(line.dropFirst(2))))
                    }
                } else if !line.isEmpty {
                    Text(inline(line)).lineSpacing(3)
                }
            }
        }
        .font(.system(size: 14))
        .textSelection(.enabled)
    }

    private func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }
}

private struct TranscriptView: View {
    let meeting: Meeting
    let live: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if meeting.segments.isEmpty {
                        Text(live ? "Listening… lines appear here every 20–30 seconds." : "Nothing was transcribed.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(meeting.segments) { segment in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Meeting.clock(segment.start))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .frame(width: 44, alignment: .trailing)
                            Text(segment.speaker.label)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(segment.speaker == .you ? Color.murmurIndigo : Color.murmurAmber)
                                .frame(width: 40, alignment: .leading)
                            Text(segment.text).font(.system(size: 14)).textSelection(.enabled).lineSpacing(2)
                        }
                        .id(segment.id)
                    }
                }
                .padding(28)
                .frame(maxWidth: 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: meeting.segments.count) { _, _ in
                if live, let last = meeting.segments.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }
}
