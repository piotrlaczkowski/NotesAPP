import SwiftUI

struct NoteDetailView: View {
    let note: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Note?
    @State private var related: Note?
    @State private var issue: String?
    @State private var working = false

    private var current: Note { state.notes.first { $0.id == note.id } ?? note }
    var body: some View {
        let n = current
        let brief = n.captureStage == .curated ? nil : n.wikiBrief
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
                    detail("Applications", n.potentialApplications.nonEmpty)
                    detail("Impact", n.impactStatement.nonEmpty)
                    detail("My note", n.url == nil ? n.content : n.annotation)
                    if n.captureStage == .extracted, brief?.model == nil, UserDefaults.standard.bool(forKey: "useGemini") {
                        Button("Generate research brief") { run { await state.retry(n.id) } }
                    }
                    if let issue = state.analysisIssue, issue.hasPrefix(n.title + ":") { Text(issue).font(.caption).foregroundStyle(.secondary) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(KnowledgeIndex.topics(n), id: \.self) { tag in
                                Button {
                                    state.graphTopic = tag
                                    state.section = .topics
                                    dismiss()
                                } label: { Label(tag, systemImage: "number").font(.caption) }.buttonStyle(.bordered)
                            }
                        }
                    }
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
                TextField("My note", text: Binding(get: { note.annotation ?? "" }, set: { note.annotation = $0 }), axis: .vertical)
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
