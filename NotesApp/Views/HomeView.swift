import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @State private var query = ""
    @State private var kind = "All sources"
    @State private var archived = false
    @State private var selected: Note?
    @State private var results: [Note] = []
    private var collection: [Note] { state.notes.filter { ($0.archived == true) == archived && $0.project == nil } }
    private var kinds: [String] { ["All sources"] + Set(collection.map { $0.category ?? "Unclassified" }).sorted() }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(archived ? "Archive" : "Research library").font(.system(.largeTitle, design: .serif).weight(.medium))
                            Text("\(collection.count) saved \(collection.count == 1 ? "source" : "sources")").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        #if os(macOS)
                        captureButton
                        #endif
                    }.padding(.bottom, 22)
                    HStack {
                        Menu {
                            Picker("Source type", selection: $kind) { ForEach(kinds, id: \.self) { Text($0) } }
                        } label: { Label(kind, systemImage: "line.3.horizontal.decrease") }
                        Menu {
                            Button("All tags") { state.tagFilter = "" }
                            ForEach(Set(collection.flatMap { KnowledgeIndex.topics($0) + $0.tags.map(KnowledgeIndex.normalize) }).sorted(), id: \.self) { tag in
                                Button(tag) { state.tagFilter = tag }
                            }
                        } label: { Label(state.tagFilter.nonEmpty ?? "Tags", systemImage: "number") }
                        Spacer()
                        Menu {
                            Button(archived ? "Show library" : "Show archive") { archived.toggle(); kind = "All sources" }
                            Button("Sync with GitHub") { Task { await state.sync() } }
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Library options")
                    }.padding(.bottom, 12)
                    if state.syncInProgress { ProgressView("Syncing library…").font(.caption).padding(.bottom, 10) }
                    if let issue = state.storageIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).padding(.bottom, 10)
                    }
                    Divider()
                    ForEach(results) { note in
                        Button { selected = note } label: { SourceRow(note: note) }.buttonStyle(.plain).accessibilityIdentifier("source-" + note.id.uuidString)
                        Divider()
                    }
                    if results.isEmpty {
                        ContentUnavailableView {
                            Label(query.isEmpty ? (archived ? "Archive is empty" : "No sources here yet") : "No matching sources", systemImage: query.isEmpty ? "books.vertical" : "magnifyingglass")
                        } description: {
                            Text(query.isEmpty ? "Capture a link or a personal note to start a collection." : "Try a title, topic, author, or phrase from the source.")
                        }
                    }
                }.padding().frame(maxWidth: 840)
                .frame(maxWidth: .infinity)
            }
            .searchable(text: $query, isPresented: $state.searching, prompt: "Search your library")
            .refreshable { await state.sync() }
            #if os(iOS)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { captureButton } }
            #else
            .navigationTitle("Library")
            #endif
            .sheet(item: $selected) { NoteDetailView(note: $0) }
            .task(id: SearchInput(query: query, kind: kind, tag: state.tagFilter, archived: archived, notes: state.notes)) {
                let sources = collection.filter { note in
                    (kind == "All sources" || (note.category ?? "Unclassified") == kind) &&
                    (state.tagFilter.isEmpty || (KnowledgeIndex.topics(note) + note.tags.map(KnowledgeIndex.normalize)).contains(state.tagFilter))
                }
                if query.isEmpty { results = sources; return }
                let text = query
                try? await Task.sleep(for: .milliseconds(130))
                guard !Task.isCancelled else { return }
                let matches = await Task.detached(priority: .userInitiated) { KnowledgeIndex.search(sources, query: text) }.value
                if !Task.isCancelled { results = matches }
            }
        }
    }

    private var captureButton: some View {
        Button { state.openCapture(tags: state.tagFilter.nonEmpty.map { [$0] } ?? []) } label: { Label("Capture", systemImage: "plus") }
            .buttonStyle(.borderedProminent).tint(.indigo).accessibilityLabel("Capture a source")
    }

    private struct SearchInput: Equatable {
        let query: String
        let kind: String
        let tag: String
        let archived: Bool
        let notes: [Note]
    }
}

struct SourceRow: View {
    let note: Note
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: note.sourceIcon).font(.headline).foregroundStyle(.indigo)
                .frame(width: 34, height: 36).background(.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(note.category ?? "Source").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(note.title).font(.headline).lineLimit(2)
                if let summary = note.wikiBrief?.summary.nonEmpty ?? note.summary.nonEmpty {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 8) {
                    if let host = note.url?.host { Text(host.replacingOccurrences(of: "www.", with: "")) }
                    Text(note.dateCreated, format: .dateTime.month(.abbreviated).day().year())
                    if note.syncStatus == .conflict { Label("Conflict", systemImage: "arrow.triangle.branch").foregroundStyle(.orange) }
                    else if note.syncStatus != .synced { Image(systemName: "icloud.and.arrow.up").accessibilityLabel("Pending backup") }
                }.font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary).padding(.top, 12)
        }.padding(.vertical, 13).contentShape(Rectangle())
    }
}

extension Note {
    var sourceIcon: String {
        switch category?.lowercased() {
        case "research paper": return "doc.text.magnifyingglass"
        case "code repository": return "chevron.left.forwardslash.chevron.right"
        case "personal note": return "pencil.line"
        case "post", "news": return "text.bubble"
        default: return "doc.plaintext"
        }
    }
}
