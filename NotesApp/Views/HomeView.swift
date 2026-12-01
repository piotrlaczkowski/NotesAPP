import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("libraryShowsCards") private var cards = true
    @AppStorage("showVisualNotebooks") private var notebooks = true
    @AppStorage("notebooksForAllSources") private var allNotebooks = false
    @State private var notebook: Note?
    @State private var selected: Note?
    @State private var filters = LibrarySearch.Filters()
    @State private var index = LibrarySearch()
    @State private var revision = 0
    @State private var results = [LibrarySearch.Hit]()
    @State private var kinds = [String]()
    @State private var kindCounts = [String:Int]()
    @AppStorage("lastReadSourceID") private var lastRead = ""
    @Namespace private var typeSelection
    @State private var tags = [String:Int]()
    @State private var sourceCount = 0
    @State private var pickingTags = false
    @State private var pinIssue: String?

    private var animation: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.18) }
    private struct Input: Equatable { let filters: LibrarySearch.Filters; let revision: Int }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(filters.archive ? "Archive" : filters.pinned ? "Pinned reading" : "Research library")
                                .font(.system(.largeTitle, design: .default).weight(.bold)).tracking(-0.9)
                            Text(filters.restricted ? "\(results.count) of \(sourceCount) sources" : "\(sourceCount) saved sources")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                        }
                        Spacer()
                        #if os(macOS)
                        captureButton
                        #endif
                    }
                    typeShelf
                    toolbar
                    if filters.restricted { activeFilters }
                    if state.syncInProgress { ProgressView("Syncing library…").font(.caption) }
                    if let issue = state.storageIssue { Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                    if let pinIssue { Text(pinIssue).font(.caption).foregroundStyle(.red) }
                    if !filters.restricted, !filters.archive, let id = UUID(uuidString: lastRead),
                       let last = state.notes.first(where: { $0.id == id && $0.archived != true && $0.project == nil }) {
                        resumeRow(last)
                    }
                    if results.isEmpty {
                        if revision == 0 { ProgressView("Opening library…").frame(maxWidth: .infinity) }
                        else { emptyResults }
                    } else { gallery }
                }.padding().frame(maxWidth: cards ? 1180 : 930).frame(maxWidth: .infinity)
            }
            .background(LinearGradient(colors: [Color.accentColor.opacity(0.055), Color.clear], startPoint: .topLeading, endPoint: .center))
            #if os(iOS)
            .searchable(text: $filters.query, isPresented: $state.searching, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search titles, tags, or evidence")
            .navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { captureButton } }
            #else
            .searchable(text: $filters.query, isPresented: $state.searching, prompt: "Search titles, tags, or evidence")
            .navigationTitle("Library")
            #endif
            .searchSuggestions {
                if filters.query.hasPrefix("#") {
                    let prefix = KnowledgeIndex.normalize(filters.query)
                    ForEach(tags.keys.sorted().filter { prefix.isEmpty || $0.hasPrefix(prefix) }.prefix(6), id: \.self) { tag in
                        Text("#" + tag).searchCompletion(tag.contains(" ") ? "#\"" + tag + "\"" : "#" + tag)
                    }
                }
            }
            .refreshable { await state.sync() }
            .sheet(item: $selected) { NoteDetailView(note: $0) }
            .sheet(item: $notebook) { VisualNotebookView(source: $0) }
            .sheet(isPresented: $pickingTags) { LibraryTagPicker(counts: tags, selected: $filters.tags) }
            .task(id: state.notes) {
                let notes = state.notes
                let work = Task.detached(priority: .userInitiated) { LibrarySearch(notes) }
                let built = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                if !Task.isCancelled { index = built; revision += 1 }
            }
            .task(id: Input(filters: filters, revision: revision)) {
                let current = filters, engine = index
                if !current.query.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                }
                let work = Task.detached(priority: .userInitiated) {
                    (engine.find(current), engine.facets(archived: current.archive))
                }
                let (hits, facets) = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
                guard !Task.isCancelled else { return }
                kinds = facets.kinds; tags = facets.tags; kindCounts = facets.counts
                sourceCount = facets.counts.values.reduce(0, +)
                withAnimation(animation) { results = hits }
            }
        }
    }

    private var typeShelf: some View {
        let popular = kinds.sorted { (kindCounts[$0] ?? 0) == (kindCounts[$1] ?? 0) ? $0 < $1 : (kindCounts[$0] ?? 0) > (kindCounts[$1] ?? 0) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                typeButton("", count: sourceCount)
                ForEach(popular.prefix(3), id: \.self) { kind in typeButton(kind, count: kindCounts[kind] ?? 0) }
                if popular.count > 3 {
                    Menu {
                        Picker("Source type", selection: $filters.kind) {
                            Text("All types").tag("")
                            ForEach(kinds, id: \.self) { Text($0).tag($0) }
                        }
                    } label: { Label(!filters.kind.isEmpty && !popular.prefix(3).contains(filters.kind) ? filters.kind : "More types", systemImage: "ellipsis") }
                    .font(.caption.weight(.medium)).buttonStyle(.borderless).padding(.leading, 5)
                }
            }.padding(.vertical, 2)
        }
    }

    private func typeButton(_ kind: String, count: Int) -> some View {
        let chosen = filters.kind == kind
        let color = kind.isEmpty ? Color.accentColor : Note.tint(for: kind)
        let labels = ["Research Paper": "Papers", "Code Repository": "Repositories", "Personal Note": "Notes", "Article": "Articles"]
        let label = kind.isEmpty ? "All" : labels[kind] ?? kind
        return Button {
            withAnimation(animation) { filters.kind = chosen ? "" : kind }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind.isEmpty ? "square.grid.2x2" : Note.icon(for: kind))
                Text(label); Text("\(count)").monospacedDigit().foregroundStyle(.secondary)
            }.font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 9)
                .foregroundStyle(chosen ? color : .primary)
                .background {
                    Capsule().fill(color.opacity(0.055))
                    if chosen {
                        Capsule().fill(color.opacity(0.16)).matchedGeometryEffect(id: "selected-type", in: typeSelection)
                    }
                }.overlay { Capsule().strokeBorder(color.opacity(chosen ? 0.58 : 0.18)) }.contentShape(Capsule())
        }.buttonStyle(CardButtonStyle()).accessibilityLabel(label + ", \(count) sources")
            .accessibilityAddTraits(chosen ? .isSelected : []).accessibilityIdentifier("library-kind-" + (kind.isEmpty ? "all" : kind))
    }

    private func resumeRow(_ source: Note) -> some View {
        HStack(spacing: 10) {
            Button { selected = source } label: {
                HStack(spacing: 10) {
                    Image(systemName: "book.pages").foregroundStyle(source.sourceTint).font(.body)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Resume reading").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Text(source.title).font(.subheadline.weight(.medium)).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button { withAnimation(animation) { lastRead = "" } } label: {
                Image(systemName: "xmark").font(.caption).frame(width: 30, height: 30)
            }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss resume reading")
        }.padding(.vertical, 5).padding(.horizontal, 12).background(source.sourceTint.opacity(0.065), in: RoundedRectangle(cornerRadius: 10))
    }

    private var toolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { pickingTags = true } label: { Label("Tags", systemImage: "number") }.accessibilityIdentifier("library-tags")
                Button { filters.pinned.toggle() } label: { Image(systemName: filters.pinned ? "pin.fill" : "pin") }
                    .tint(filters.pinned ? .indigo : .secondary)
                    .accessibilityLabel(filters.pinned ? "Show all sources" : "Show pinned sources")
                Menu {
                    Picker("Sort", selection: $filters.order) { ForEach(LibrarySearch.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: { Label("Sort", systemImage: "arrow.up.arrow.down") }
                Button { withAnimation(animation) { cards.toggle() } } label: { Image(systemName: cards ? "list.bullet" : "square.grid.2x2") }
                    .accessibilityLabel(cards ? "Switch to list" : "Switch to cards")
                Menu {
                    Button(filters.archive ? "Show library" : "Show archive") {
                        let archive = !filters.archive
                        filters = .init(archive: archive, order: filters.order)
                    }
                    Button("Sync with GitHub") { Task { await state.sync() } }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Library options")
            }.font(.subheadline).buttonStyle(.bordered)
        }
    }
    private var activeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if !filters.query.isEmpty { chip(filters.query) { filters.query = "" } }
                if !filters.kind.isEmpty { chip(filters.kind) { filters.kind = "" } }
                ForEach(filters.tags.sorted(), id: \.self) { tag in chip("#" + tag) { filters.tags.remove(tag) } }
                if filters.pinned { chip("Pinned") { filters.pinned = false } }
                Button("Clear all") { clearFilters() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func chip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 4) { Text(title).lineLimit(1); Image(systemName: "xmark").font(.caption2) }
                .font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 5)
                .foregroundStyle(Color.accentColor).background(Color.accentColor.opacity(0.12), in: Capsule())
        }.buttonStyle(.plain).accessibilityLabel("Remove " + title)
    }
    @ViewBuilder private var gallery: some View {
        let terms = LibrarySearch.Query(filters.query).terms
        if cards {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 252, maximum: 560), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(results) { hit in
                    let note = hit.note
                    NotesCardView(hit: hit, terms: terms, selectedTags: filters.tags, onTag: toggleTag, onTap: { selected = note },
                                  onPin: { togglePin(note) }, onNotebook: SourceNotebook.enabled(for: note, show: notebooks, allSources: allNotebooks) ? { notebook = note } : nil)
                        .contextMenu { actions(note) }
                }
            }
        } else {
            ForEach(results) { hit in
                Button { selected = hit.note } label: { SourceRow(note: hit.note, hit: hit, terms: terms) }
                    .buttonStyle(.plain).accessibilityIdentifier("source-" + hit.id.uuidString).contextMenu { actions(hit.note) }
                Divider()
            }
        }
    }
    private var emptyResults: some View {
        ContentUnavailableView {
            Label(filters.restricted ? "No matching sources" : filters.archive ? "Archive is empty" : "No sources here yet", systemImage: filters.restricted ? "magnifyingglass" : "books.vertical")
        } description: {
            Text(filters.restricted ? "Remove a filter or try a shorter search." : "Save a paper, link or note to your library.")
        } actions: {
            if filters.restricted { Button("Clear filters") { clearFilters() } }
            else if !filters.archive { captureButton }
        }
    }
    private func clearFilters() { filters = .init(archive: filters.archive, order: filters.order) }
    private func toggleTag(_ tag: String) {
        if filters.tags.contains(tag) { filters.tags.remove(tag) } else { filters.tags.insert(tag) }
    }
    @ViewBuilder private func actions(_ note: Note) -> some View {
        Button { togglePin(note) } label: { Label(note.isPinned == true ? "Unpin source" : "Pin for reading", systemImage: "pin") }
        if let url = note.url {
            Link(destination: url) { Label("Open original", systemImage: "arrow.up.right.square") }
            ShareLink(item: note.title + "\n" + url.absoluteString) { Label("Share citation", systemImage: "quote.opening") }
        }
    }
    private func togglePin(_ note: Note) {
        Task { do { try await state.togglePin(note); pinIssue = nil } catch { pinIssue = error.localizedDescription } }
    }
    private var captureButton: some View {
        Button { state.openCapture(tags: Array(filters.tags.union(LibrarySearch.Query(filters.query).tags)).sorted()) } label: { Label("Capture", systemImage: "plus") }
            .buttonStyle(.borderedProminent).tint(.indigo).accessibilityLabel("Capture a source")
    }
}

private struct LibraryTagPicker: View {
    let counts: [String:Int]
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    var body: some View {
        NavigationStack {
            List {
                ForEach(counts.keys.filter { query.isEmpty || $0.contains(KnowledgeIndex.normalize(query)) }.sorted {
                    counts[$0] == counts[$1] ? $0 < $1 : counts[$0]! > counts[$1]!
                }, id: \.self) { tag in
                    Button {
                        if selected.contains(tag) { selected.remove(tag) } else { selected.insert(tag) }
                    } label: {
                        HStack {
                            Image(systemName: selected.contains(tag) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(tag) ? Color.accentColor : .secondary)
                            Text(tag); Spacer(); Text("\(counts[tag] ?? 0)").foregroundStyle(.secondary).monospacedDigit()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(tag).accessibilityAddTraits(selected.contains(tag) ? .isSelected : [])
                }
            }.searchable(text: $query, prompt: "Find a tag").navigationTitle("Filter by tag")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty) }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        #if os(macOS)
        .frame(minWidth: 350, idealWidth: 450, minHeight: 350, idealHeight: 510)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }
}
struct SourceRow: View {
    let note: Note
    var hit: LibrarySearch.Hit? = nil
    var terms: [String] = []
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: note.sourceIcon).font(.headline).foregroundStyle(note.sourceTint)
                .frame(width: 34, height: 36).background(note.sourceTint.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 5) {
                Text(note.category ?? "Source").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                MatchedText(value: note.title, terms: terms).font(.headline).lineLimit(2)
                if let field = hit?.field { Text("Match in " + field.lowercased()).font(.caption2.weight(.semibold)).foregroundStyle(note.sourceTint) }
                if let summary = hit?.snippet ?? note.displayedWikiBrief?.summary.nonEmpty ?? note.summary.nonEmpty {
                    MatchedText(value: summary, terms: terms).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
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
    var sourceIcon: String { Self.icon(for: category) }
    static func icon(for category: String?) -> String {
        switch category?.lowercased() {
        case "research paper": return "doc.text.magnifyingglass"
        case "code repository": return "chevron.left.forwardslash.chevron.right"
        case "personal note": return "pencil.line"
        case "post", "news": return "text.bubble"
        default: return "doc.plaintext"
        }
    }
}
