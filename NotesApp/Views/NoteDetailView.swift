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

    private var current: Note { state.notes.first { $0.id == note.id } ?? note }
    var body: some View {
        let n = current
        let brief = n.displayedWikiBrief
        let connections = Array(KnowledgeIndex.related(to: n, in: state.notes).prefix(5))
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(n.category ?? "Source", systemImage: n.sourceIcon).font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
                    Text(n.title).font(.system(.title, design: .serif).weight(.medium)).textSelection(.enabled)
                    if let url = n.url { Link(destination: url) { Label(url.host ?? "Open original", systemImage: "arrow.up.right.square") } }
                    Text(n.dateCreated, format: .dateTime.month(.wide).day().year()).font(.caption).foregroundStyle(.secondary)
                    Divider()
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
                    Button { reviewing = true } label: { Label("Re-evaluate with AI", systemImage: "sparkles") }
                        .buttonStyle(.borderedProminent).tint(n.sourceTint).disabled(n.syncStatus == .conflict)
                    if SourceNotebook.enabled(for: n, show: notebooks, allSources: allNotebooks) {
                        Button { notebook = true } label: { Label("Open visual notebook", systemImage: "book.pages") }.buttonStyle(.bordered)
                    }
                    if let assessment = n.assessment {
                        Text("Reviewed \(assessment.date.formatted(date: .abbreviated, time: .omitted)) · \(assessment.model)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let model = brief?.model { Label("Wiki brief · " + model, systemImage: "sparkles").font(.caption).foregroundStyle(.secondary) }
                    detail("Summary", brief?.summary.nonEmpty ?? n.summary.nonEmpty)
                    detail("Main contribution", brief?.contribution.nonEmpty ?? n.whatIsIt)
                    detail("Why keep it", brief?.whyKeep.nonEmpty ?? n.whyAdvantageous)
                    let insights = brief?.insights.isEmpty == false ? brief!.insights : n.keyInsights
                    if !insights.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Takeaways").font(.headline)
                            ForEach(Array(insights.enumerated()), id: \.offset) { _, text in Text("•  " + text).textSelection(.enabled) }
                        }
                    }
                    let guide = n.assessment?.guide ?? brief?.guide
                    detail("Problem", guide?.problem)
                    detail("Approach", guide?.method)
                    detail("Added value", guide?.addedValue)
                    detail("Try next", guide?.nextSteps?.map { "•  " + $0 }.joined(separator: "\n"))
                    detail("Open questions", guide?.openQuestions?.map { "•  " + $0 }.joined(separator: "\n"))
                    detail("Evidence", (n.assessment?.evidence ?? brief?.evidence)?.map { "•  " + $0 }.joined(separator: "\n"))
                    detail("Limitations", (n.assessment?.limitations ?? brief?.limitations)?.map { "•  " + $0 }.joined(separator: "\n"))
                    detail("Applications", n.potentialApplications.nonEmpty)
                    detail("Impact", n.impactStatement.nonEmpty)
                    detail(n.category == "Research Brief" ? "Research report" : "My note", n.url == nil ? n.content : n.annotation)
                    if n.url == nil { detail("My annotation", n.annotation) }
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
                    if n.url != nil, !n.content.isEmpty {
                        Divider()
                        DisclosureGroup("Saved source text") { Text(n.content).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8) }
                    }
                    if let issue { Text(issue).foregroundStyle(.red) }
                }.frame(maxWidth: 720, alignment: .leading).padding(22).frame(maxWidth: .infinity)
            }
            .navigationTitle("Source")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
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
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 620, minHeight: 420, idealHeight: 620)
        #endif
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
