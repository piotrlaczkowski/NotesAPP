import SwiftUI

struct NoteDetailView: View {
    let note: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Note?
    @State private var related: Note?
    @State private var issue: String?
    @State private var working = false
    @AppStorage("showVisualNotebooks") private var notebooks = true
    @AppStorage("notebooksForAllSources") private var allNotebooks = false
    @State private var notebook = false
    @State private var reviewing = false
    @State private var addingTag = false
    @State private var newTag = ""
    @State private var page = ReaderPage.overview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lastReadSourceID") private var lastRead = ""
    private enum ReaderPage: String, CaseIterable { case overview = "Overview", evidence = "Evidence", notes = "My notes" }

    private var current: Note { state.notes.first { $0.id == note.id } ?? note }
    var body: some View {
        let n = current
        let brief = n.displayedWikiBrief
        let connections = Array(KnowledgeIndex.related(to: n, in: state.notes).prefix(5))
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    readerCover(n)
                    if n.syncStatus == .conflict {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("This source also changed on GitHub.").font(.headline)
                            Text("Keep the GitHub version here and save your edits as a separate source.")
                            Button("Keep both versions") {
                                run { try await RepositoryManager.shared.keepBoth(n); await state.sync() }
                            }
                        }
                    }
                    if n.needsExtraction {
                        Label("Link saved. Waiting to read the source.", systemImage: "clock")
                        Button("Retry reading") { run { await state.retry(n.id) } }
                    }
                    readerActions(n)
                    Picker("Reading section", selection: $page) {
                        ForEach(ReaderPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).accessibilityIdentifier("reader-sections")
                    if let assessment = n.assessment {
                        Text("Reviewed \(assessment.date.formatted(date: .abbreviated, time: .omitted)) · \(assessment.model)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let model = brief?.model { Label("Wiki brief · " + model, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary) }
                    Group {
                        switch page {
                        case .overview: overview(n)
                        case .evidence: evidence(n)
                        case .notes: annotations(n)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: page)
                    if let issue = state.analysisIssue, issue.hasPrefix(n.title + ":") { Text(issue).font(.caption).foregroundStyle(.secondary) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(KnowledgeIndex.topics(n), id: \.self) { tag in
                                Button {
                                    state.graphSource = nil
                                    state.graphTopic = tag
                                    state.section = .topics
                                    dismiss()
                                } label: { Label(tag, systemImage: "number").font(.caption) }.buttonStyle(.bordered)
                            }
                        }
                    }
                    Button {
                        state.graphTopic = ""
                        state.graphSource = n.id
                        state.section = .topics
                        dismiss()
                    } label: { Label("Explore connections", systemImage: "point.3.connected.trianglepath.dotted") }
                    if !connections.isEmpty {
                        Divider()
                        Text("Related sources").font(.headline)
                        ForEach(connections, id: \.0.id) { other, topics in
                            Button { related = other } label: {
                                VStack(alignment: .leading) { Text(other.title); Text(topics.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                            }.buttonStyle(.plain)
                        }
                    }
                    if let issue { Text(issue).foregroundStyle(.red) }
                }.frame(maxWidth: 720, alignment: .leading).padding(22).frame(maxWidth: .infinity)
            }
            .navigationTitle("Source")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityLabel("Close source reader")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Edit") { editing = n }
                    Menu {
                        Button { run { try await state.togglePin(n) } } label: {
                            Label(n.isPinned == true ? "Unpin source" : "Pin for reading", systemImage: n.isPinned == true ? "pin.slash" : "pin")
                        }
                        Button("Add tag") { newTag = ""; addingTag = true }
                        let projects = state.notes.filter { $0.project != nil && $0.archived != true }
                        if !projects.isEmpty {
                            Menu("Add to project") {
                                ForEach(projects) { project in Button(project.title) { addTags(project.tags, to: n) } }
                            }
                        }
                        if let url = n.url { ShareLink(item: url) }
                        Button(n.archived == true ? "Restore to library" : "Move to archive") {
                            run {
                                var updated = n
                                updated.archived = !(n.archived ?? false)
                                try await NoteRepository.shared.save(updated)
                                await state.reload()
                                Task { await state.autoSync(force: true) }
                                dismiss()
                            }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Source options")
                }
            }
            .alert("Add tag", isPresented: $addingTag) {
                TextField("Tag", text: $newTag)
                Button("Add") { addTags(newTag.components(separatedBy: ","), to: n) }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $notebook) { VisualNotebookView(source: n) }
            .sheet(isPresented: $reviewing) { BriefReviewView(source: n) }
            .sheet(item: $editing) { EditSourceView(note: $0) }
            .sheet(item: $related) { NoteDetailView(note: $0) }
        }.disabled(working)
        .onAppear { if current.archived != true { lastRead = current.id.uuidString } }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 620, minHeight: 420, idealHeight: 620)
        #endif
    }

    private func readerCover(_ n: Note) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Label(n.category ?? "Source", systemImage: n.sourceIcon).font(.subheadline.weight(.bold)).foregroundStyle(n.sourceTint)
                Spacer()
                Button { run { try await state.togglePin(n) } } label: {
                    Image(systemName: n.isPinned == true ? "pin.fill" : "pin").frame(width: 32, height: 32)
                }.buttonStyle(.plain).foregroundStyle(n.sourceTint).accessibilityLabel(n.isPinned == true ? "Unpin source" : "Pin for reading")
            }
            Text(n.title).font(.system(.title, design: .default).weight(.bold)).tracking(-0.5).textSelection(.enabled)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { readerMetadata(n) }
                VStack(alignment: .leading, spacing: 5) { readerMetadata(n) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            .background(LinearGradient(colors: [n.sourceTint.opacity(0.15), n.sourceTint.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(n.sourceTint.opacity(0.22)) }
    }

    @ViewBuilder private func readerMetadata(_ n: Note) -> some View {
        if let url = n.url { Link(destination: url) { Label(url.host ?? "Open original", systemImage: "arrow.up.right").font(.caption.weight(.semibold)) } }
        Text(n.dateCreated, format: .dateTime.month(.abbreviated).day().year()).font(.caption).foregroundStyle(.secondary)
    }
    private func readerActions(_ n: Note) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actionButtons(n) }
            VStack(alignment: .leading, spacing: 8) { actionButtons(n) }
        }
    }
    @ViewBuilder private func actionButtons(_ n: Note) -> some View {
        if SourceNotebook.enabled(for: n, show: notebooks, allSources: allNotebooks) {
            Button { notebook = true } label: { Label("Visual notebook", systemImage: "square.3.layers.3d") }
                .buttonStyle(.borderedProminent).tint(.indigo).accessibilityLabel("Open visual notebook")
        }
        Button { reviewing = true } label: { Label("Re-evaluate with AI", systemImage: "sparkles") }
            .buttonStyle(.bordered).disabled(n.syncStatus == .conflict)
    }
    @ViewBuilder private func overview(_ n: Note) -> some View {
        let brief = n.displayedWikiBrief
        let paper = SourceNotebook(n)
        let guide = n.assessment?.guide ?? brief?.guide
        let main = paper.finding ?? brief?.contribution.nonEmpty ?? n.whatIsIt?.nonEmpty
        if let main {
            VStack(alignment: .leading, spacing: 6) {
                Label("Main finding", systemImage: "scope").font(.caption.weight(.bold)).foregroundStyle(n.sourceTint)
                Text(main).font(.system(.title3, design: .serif).weight(.medium)).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        detail("Summary", brief?.summary.nonEmpty ?? n.summary.nonEmpty)
        let contribution = brief?.contribution.nonEmpty ?? n.whatIsIt
        if contribution != main { detail("Main contribution", contribution) }
        detail("Why keep it", brief?.whyKeep.nonEmpty ?? n.whyAdvantageous)
        let insights = brief?.insights.isEmpty == false ? brief?.insights ?? [] : n.keyInsights
        detail("Takeaways", bullets(insights))
        detail("Problem", guide?.problem)
        detail("Approach", guide?.method)
        if guide?.addedValue != main { detail("Added value", guide?.addedValue) }
        detail("Try next", bullets(guide?.nextSteps ?? []))
        detail("Open questions", bullets(guide?.openQuestions ?? []))
        detail("Applications", n.potentialApplications.nonEmpty)
        detail("Impact", n.impactStatement.nonEmpty)
        if n.url == nil { detail(n.projectID == nil ? "Note" : "Research report", n.content.nonEmpty) }
    }
    @ViewBuilder private func evidence(_ n: Note) -> some View {
        let paper = SourceNotebook(n)
        let brief = n.displayedWikiBrief
        let savedEvidence = n.assessment?.evidence ?? brief?.evidence ?? []
        let savedLimits = n.assessment?.limitations ?? brief?.limitations ?? []
        let facts = savedEvidence.isEmpty ? paper.evidence : savedEvidence
        let limits = savedLimits.isEmpty ? paper.limitations : savedLimits
        if let measure = paper.reportedMeasure {
            Text(measure).font(.system(.largeTitle, design: .rounded).bold()).foregroundStyle(n.sourceTint)
        }
        detail("Evidence", bullets(facts))
        detail("Limitations", bullets(limits))
        if let citations = n.citations, !citations.isEmpty {
            Text("Sources cited").font(.headline)
            ForEach(Array(citations.enumerated()), id: \.offset) { i, citation in
                if let id = citation.sourceID, let cited = state.notes.first(where: { $0.id == id }) {
                    Button("[\(i + 1)]  " + citation.title) { related = cited }.buttonStyle(.borderless)
                } else if let url = CaptureItem.webURL(citation.url.absoluteString) {
                    Link("[\(i + 1)]  " + citation.title, destination: url)
                }
            }
        }
        if facts.isEmpty && limits.isEmpty && (n.citations ?? []).isEmpty {
            Text("This source has no extracted evidence yet.").font(.callout).foregroundStyle(.secondary)
        }
        if !n.content.isEmpty {
            DisclosureGroup("Saved source text") {
                Text(n.content).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
            }
        }
    }
    @ViewBuilder private func annotations(_ n: Note) -> some View {
        if n.url == nil { detail("Saved note", n.content.nonEmpty) }
        if let annotation = n.annotation?.nonEmpty { detail("My annotation", annotation) }
        else { Text("Add what you want to remember or try.").foregroundStyle(.secondary).font(.callout) }
        Button { editing = n } label: { Label(n.annotation?.nonEmpty == nil ? "Add annotation" : "Edit annotation", systemImage: "square.and.pencil") }
            .buttonStyle(.bordered)
    }
    private func bullets(_ values: [String]) -> String? {
        values.isEmpty ? nil : values.map { "•  " + $0 }.joined(separator: "\n")
    }

    @ViewBuilder private func detail(_ name: String, _ value: String?) -> some View {
        if let text = value?.nonEmpty {
            VStack(alignment: .leading, spacing: 6) { Text(name).font(.headline); Text(text).textSelection(.enabled) }
        }
    }

    private func addTags(_ tags: [String], to source: Note) {
        run {
            var updated = source
            updated.manualTags = KnowledgeIndex.tags((source.manualTags ?? []) + tags)
            updated.tags = KnowledgeIndex.tags(source.tags + tags)
            try await NoteRepository.shared.save(updated)
            await state.reload()
            await state.autoSync(force: true)
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        working = true
        Task { do { try await action() } catch { issue = error.localizedDescription }; working = false }
    }
}

private struct EditSourceView: View {
    @State var note: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $note.title, axis: .vertical)
                TextField("Category", text: Binding(get: { note.category ?? "" }, set: { note.category = $0.nonEmpty }))
                TextField("Summary", text: $note.summary, axis: .vertical)
                TextField("Main contribution", text: Binding(get: { note.whatIsIt ?? "" }, set: { note.whatIsIt = $0 }), axis: .vertical)
                TextField("Why keep it", text: Binding(get: { note.whyAdvantageous ?? "" }, set: { note.whyAdvantageous = $0 }), axis: .vertical)
                if note.url == nil {
                    TextField(note.projectID == nil ? "Note text" : "Research report", text: $note.content, axis: .vertical)
                        .lineLimit(4...12)
                }
                TextField(note.url == nil ? "My annotation" : "My note", text: Binding(get: { note.annotation ?? "" }, set: { note.annotation = $0.nonEmpty }), axis: .vertical)
                TagEditorView(tags: $note.tags)
                if let problem { Text(problem).foregroundStyle(.red) }
            }.formStyle(.grouped).navigationTitle("Edit source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            do {
                                note.captureStage = note.needsExtraction ? .queuedEdited : .curated
                                note.manualTags = KnowledgeIndex.tags(note.tags)
                                try await NoteRepository.shared.save(note)
                                await state.reload()
                                Task { await state.autoSync(force: true) }
                                dismiss()
                            } catch { problem = error.localizedDescription }
                        }
                    }.disabled(note.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 380)
        #endif
    }
}
