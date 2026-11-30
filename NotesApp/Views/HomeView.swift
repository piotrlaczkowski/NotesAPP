import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("libraryShowsCards") private var cards = true
    @AppStorage("showVisualNotebooks") private var notebooks = true
    @AppStorage("notebooksForAllSources") private var allNotebooks = false
    @State private var notebook: Note?
    @State private var pinnedOnly = false
    @State private var pinIssue: String?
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
                            Text(archived ? "Archive" : pinnedOnly ? "Pinned reading" : "Research library").font(.system(.largeTitle, design: .serif).weight(.medium))
                            Text("\(results.count) \(pinnedOnly ? "pinned" : "saved") \(results.count == 1 ? "source" : "sources")").font(.subheadline).foregroundStyle(.secondary)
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
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { pinnedOnly.toggle() }
                        } label: { Image(systemName: pinnedOnly ? "pin.fill" : "pin") }
                            .accessibilityLabel(pinnedOnly ? "Show all sources" : "Show pinned sources")
                            .help(pinnedOnly ? "Show all sources" : "Show pinned sources")
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { cards.toggle() }
                        } label: { Image(systemName: cards ? "list.bullet" : "square.grid.2x2") }
                            .accessibilityLabel(cards ? "Switch to list" : "Switch to cards")
                            .help(cards ? "Switch to list" : "Switch to cards")
                        Menu {
                            Button(archived ? "Show library" : "Show archive") { archived.toggle(); kind = "All sources" }
                            Button("Sync with GitHub") { Task { await state.sync() } }
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Library options")
                    }.padding(.bottom, 12)
                    if state.syncInProgress { ProgressView("Syncing library…").font(.caption).padding(.bottom, 10) }
                    if let issue = state.storageIssue {
                        Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange).padding(.bottom, 10)
                    }
                    if let pinIssue { Text(pinIssue).font(.caption).foregroundStyle(.red) }
                    if cards {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 265, maximum: 560), spacing: 14, alignment: .top)], spacing: 14) {
                            ForEach(results) { note in
                                NotesCardView(note: note, onTap: { selected = note }, onPin: { togglePin(note) }, onNotebook: SourceNotebook.enabled(for: note, show: notebooks, allSources: allNotebooks) ? { notebook = note } : nil)
                                    .contextMenu { actions(note) }
                            }
                        }.padding(.top, 5)
                    } else {
                        Divider()
                        ForEach(results) { note in
                            Button { selected = note } label: { SourceRow(note: note) }
                                .buttonStyle(.plain).accessibilityIdentifier("source-" + note.id.uuidString)
                                .contextMenu { actions(note) }
                            Divider()
                        }
                    }
                    if results.isEmpty {
                        let filtered = !query.isEmpty || !state.tagFilter.isEmpty || kind != "All sources"
                        ContentUnavailableView {
                            if filtered { Label("No matching sources", systemImage: "magnifyingglass") }
                            else if pinnedOnly { Label("No pinned sources", systemImage: "pin") }
                            else { Label(archived ? "Archive is empty" : "No sources here yet", systemImage: "books.vertical") }
                        } description: {
                            if filtered { Text("Try a different search or clear the filters.") }
                            else if pinnedOnly { Text("Pin a source to return to it here.") }
                            else if !archived { Text("Capture a link or a personal note to start a collection.") }
                        } actions: {
                            if filtered { Button("Clear filters") { query = ""; state.tagFilter = ""; kind = "All sources" } }
                            else if pinnedOnly { Button("Show library") { pinnedOnly = false } }
                        }
                    }
                }.padding().frame(maxWidth: cards ? 1180 : 840)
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
            .sheet(item: $notebook) { VisualNotebookView(source: $0) }
            .task(id: SearchInput(query: query, kind: kind, tag: state.tagFilter, archived: archived, pinned: pinnedOnly, notes: state.notes)) {
                let sources = collection.filter { note in
                    (!pinnedOnly || note.isPinned == true) &&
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

    @ViewBuilder private func actions(_ note: Note) -> some View {
        Button { togglePin(note) } label: { Label(note.isPinned == true ? "Unpin source" : "Pin for reading", systemImage: "pin") }
        if let url = note.url {
            Link(destination: url) { Label("Open original", systemImage: "arrow.up.right.square") }
            ShareLink(item: note.title + "\n" + url.absoluteString) { Label("Share citation", systemImage: "quote.opening") }
        }
    }

    private func togglePin(_ note: Note) {
        Task {
            do { try await state.togglePin(note); pinIssue = nil }
            catch { pinIssue = error.localizedDescription }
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
        let pinned: Bool
        let notes: [Note]
    }
}

struct SourceRow: View {
    let note: Note
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: note.sourceIcon).font(.headline).foregroundStyle(note.sourceTint)
                .frame(width: 34, height: 36).background(note.sourceTint.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(note.category ?? "Source").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Text(note.title).font(.headline).lineLimit(2)
                if let summary = note.displayedWikiBrief?.summary.nonEmpty ?? note.summary.nonEmpty {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 8) {
                    if let host = note.url?.host { Text(host.replacingOccurrences(of: "www.", with: "")) }
                    Text(note.dateCreated, format: .dateTime.month(.abbreviated).day().year())
                    if note.isPinned == true { Image(systemName: "pin.fill").accessibilityLabel("Pinned for reading") }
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
