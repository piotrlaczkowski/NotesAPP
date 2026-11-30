import SwiftUI

struct ProjectsView: View {
    @EnvironmentObject private var state: AppState
    @State private var creating = false
    @State private var archived = false
    private var projects: [Note] { state.notes.filter { $0.project != nil && ($0.archived == true) == archived } }

    var body: some View {
        NavigationStack {
            List {
                ForEach(projects) { project in
                    NavigationLink { ProjectDetail(id: project.id) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(project.title, systemImage: "folder").font(.headline)
                            Text(project.project?.question ?? "").lineLimit(2).foregroundStyle(.secondary)
                            Text("\(KnowledgeIndex.projectSources(project, in: state.notes).count) sources · \(project.project?.cadence.label ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }.padding(.vertical, 6)
                    }
                }
            }
            .overlay {
                if projects.isEmpty && archived {
                    ContentUnavailableView("No archived projects", systemImage: "archivebox")
                } else if projects.isEmpty {
                    ContentUnavailableView {
                        Label("Collect a topic in one place", systemImage: "folder")
                    } description: {
                        Text("Choose tags and a research question. Matching sources collect here, along with scheduled findings.")
                    } actions: { Button("Create project") { creating = true }.buttonStyle(.borderedProminent) }
                }
            }
            .navigationTitle(archived ? "Archived projects" : "Projects")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu { Button(archived ? "Show active projects" : "Show archived projects") { archived.toggle() } } label: { Image(systemName: "ellipsis.circle") }
                    Button { creating = true } label: { Label("New project", systemImage: "plus") }
                }
            }
            .sheet(isPresented: $creating) { ProjectEditor(source: nil) }
        }
    }
}

struct ProjectDetail: View {
    let id: UUID
    @EnvironmentObject private var state: AppState
    @State private var editing: Note?
    @State private var selected: Note?
    @State private var issue: String?
    @State private var submitting = false
    @AppStorage("autoSyncEnabled") private var automatic = true
    var body: some View {
        Group {
            if let note = state.notes.first(where: { $0.id == id }), let plan = note.project {
                let sources = KnowledgeIndex.projectSources(note, in: state.notes)
                let pending = KnowledgeIndex.pendingRequest(for: note, in: state.notes)
                let watching = automatic && note.syncStatus == .synced ? pending : nil
                List {
                    Section {
                        Text(plan.question).font(.system(.title2, design: .serif))
                        Text(note.tags.map { "#" + $0 }.joined(separator: "  ")).foregroundStyle(.indigo)
                        Label(plan.cadence.label + (plan.discover ? " · Library and web" : " · Library only"), systemImage: "calendar")
                            .font(.subheadline)
                        if note.archived == true {
                            Label("Research paused", systemImage: "pause.circle")
                        } else {
                            HStack {
                                Button("Capture source") { state.openCapture(tags: note.tags) }.buttonStyle(.borderedProminent)
                                if pending == nil {
                                    Button("Run deep dive") { submit(note) }
                                        .buttonStyle(.bordered).disabled(submitting || state.syncInProgress)
                                } else {
                                    Button(note.syncStatus == .synced ? "Check for findings" : "Sync request") {
                                        Task { await state.sync() }
                                    }.buttonStyle(.bordered).disabled(state.syncInProgress)
                                }
                            }
                        }
                        if pending != nil {
                            Label(note.syncStatus == .synced ? "Research requested on GitHub" : "Research request saved on this device", systemImage: "clock")
                                .font(.caption).foregroundStyle(.secondary)
                            if note.syncStatus != .synced, let status = state.syncMessage { Text(status).font(.caption) }
                        }
                        if let issue { Text(issue).font(.caption).foregroundStyle(.red) }
                    }
                    Section("Deep dives") {
                        let findings = sources.filter { $0.projectID == id }
                        if findings.isEmpty { Text("Completed research reports appear here.").foregroundStyle(.secondary) }
                        ForEach(findings) { source in Button { selected = source } label: { SourceRow(note: source) }.buttonStyle(.plain) }
                    }
                    Section("Tagged sources") {
                        let tagged = sources.filter { $0.projectID != id }
                        if tagged.isEmpty { Text("Capture or tag a source to add it to this project.").foregroundStyle(.secondary) }
                        ForEach(tagged) { source in Button { selected = source } label: { SourceRow(note: source) }.buttonStyle(.plain) }
                    }
                }.navigationTitle(note.title)
                    .toolbar { ToolbarItem(placement: .primaryAction) { Button("Edit project") { editing = note } } }
                    .refreshable { await state.sync() }
                    .task(id: watching) {
                        guard watching != nil else { return }
                        // Watch while this project is open. Manual refresh remains available after the wait.
                        for _ in 0..<12 {
                            do { try await Task.sleep(for: .seconds(30)) } catch { return }
                            await state.autoSync(force: true)
                        }
                    }
            }
        }
        .sheet(item: $editing) { ProjectEditor(source: $0) }
        .sheet(item: $selected) { NoteDetailView(note: $0) }
    }

    private func submit(_ note: Note) {
        submitting = true
        issue = nil
        Task {
            defer { submitting = false }
            var updated = note
            updated.project?.requestID = UUID()
            do {
                try await NoteRepository.shared.save(updated)
                await state.reload()
                await state.sync()
            } catch { issue = error.localizedDescription }
        }
    }
}

struct ProjectEditor: View {
    let source: Note?
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var tags: String
    @State private var question: String
    @State private var cadence: ResearchCadence
    @State private var discover: Bool
    @State private var searchQuery: String
    @State private var error: String?
    @State private var saving = false

    init(source: Note?, topic: String? = nil) {
        self.source = source
        _title = State(initialValue: source?.title ?? topic ?? "")
        _tags = State(initialValue: source?.tags.joined(separator: ", ") ?? topic ?? "")
        _question = State(initialValue: source?.project?.question ?? "")
        _cadence = State(initialValue: source?.project?.cadence ?? .manual)
        _discover = State(initialValue: source?.project?.discover ?? false)
        _searchQuery = State(initialValue: source?.project?.searchQuery ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Collection") {
                    TextField("Project name", text: $title)
                    TextField("Tags, separated by commas", text: $tags)
                }
                Section("Deep dive") {
                    TextField("Research question (optional)", text: $question, axis: .vertical).lineLimit(2...5)
                    Picker("Schedule", selection: $cadence) { ForEach(ResearchCadence.allCases, id: \.self) { Text($0.label).tag($0) } }
                    Toggle("Discover papers and GitHub repos", isOn: $discover)
                    if discover {
                        TextField("Search terms (defaults to project tags)", text: $searchQuery)
                        Text("Deep dives search Crossref and GitHub for source records.").font(.caption).foregroundStyle(.secondary)
                    }
                    if cadence != .manual { Text("GitHub checks around 06:17 UTC. Weekly runs start on Monday and monthly runs on the first.").font(.caption).foregroundStyle(.secondary) }
                }
                if var existing = source {
                    Button(existing.archived == true ? "Restore project" : "Archive project and pause research") {
                        existing.archived = !(existing.archived ?? false)
                        Task {
                            do {
                                try await NoteRepository.shared.save(existing)
                                await state.reload()
                                Task { await state.autoSync(force: true) }
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.formStyle(.grouped).navigationTitle(source == nil ? "New project" : "Edit project")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            let topics = KnowledgeIndex.tags(tags.components(separatedBy: ","))
                            var note = source ?? Note(title: name, summary: "", content: "", category: "Research Project")
                            note.title = name
                            note.tags = topics.isEmpty ? [name] : topics
                            note.manualTags = note.tags
                            note.summary = question.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "What are the main contributions, evidence and open questions about \(name)?"
                            note.project = ResearchProject(question: note.summary, cadence: cadence, discover: discover, requestID: source?.project?.requestID, searchQuery: searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty)
                            do {
                                try await NoteRepository.shared.save(note)
                                await state.reload()
                                Task { await state.autoSync(force: true) }
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(saving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 450, minHeight: 390)
        #endif
    }
}
