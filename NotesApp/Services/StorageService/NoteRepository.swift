import Foundation

enum LibraryError: LocalizedError {
    case changed, unreadable(String), emptyCapture
    var errorDescription: String? {
        switch self {
        case .changed: return "This source changed while it was open. Reopen it to edit the latest copy."
        case .unreadable(let path): return "The library could not be read. The original file is at \(path)."
        case .emptyCapture: return "Enter a web link or some text to save."
        }
    }
}

actor NoteRepository {
    static let shared = NoteRepository(directory: LibraryLocation.directory("Notes"))
    static let notesDidChangeNotification = Notification.Name("NotesDidChange")

    private let directory: URL
    private var file: URL { directory.appendingPathComponent("notes.json") }
    private var notes: [Note]?
    init(directory: URL) { self.directory = directory }

    func snapshot() throws -> [Note] {
        if let notes { return notes }
        let loaded: [Note]
        do {
            loaded = try JSONDecoder().decode([Note].self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            loaded = []
        } catch { throw LibraryError.unreadable(file.path) }
        notes = loaded
        return loaded
    }

    // Everything through the atomic replacement runs within one actor turn.
    private func persist(_ next: [Note]) throws {
        guard next != notes else { return }
        let data = try JSONEncoder().encode(next)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: file.path) {
            let previous = try Data(contentsOf: file)
            try previous.write(to: directory.appendingPathComponent("notes.previous.json"), options: .atomic)
        }
        try data.write(to: file, options: .atomic)
        notes = next
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.notesDidChangeNotification, object: nil) }
    }

    func fetchAll() -> [Note] {
        ((try? snapshot()) ?? []).filter { $0.archived != true && $0.project == nil }.sorted { $0.dateCreated > $1.dateCreated }
    }

    func fetch(id: UUID) -> Note? { try? snapshot().first { $0.id == id } }

    func pendingCount() -> Int { ((try? snapshot()) ?? []).filter { $0.syncStatus != .synced }.count }

    func save(_ note: Note) throws {
        var all = try snapshot()
        var updated = note
        if let index = all.firstIndex(where: { $0.id == note.id }) {
            let current = all[index]
            guard current.dateModified == note.dateModified else { throw LibraryError.changed }
            updated.remote = current.remote
            updated.syncStatus = current.syncStatus == .conflict ? .conflict : .pending
            updated.wikiBrief = nil
            updated.dateModified = Date()
            all[index] = updated
        } else {
            updated.syncStatus = .pending
            all.append(updated)
        }
        try persist(all)
    }

    @discardableResult
    func capture(_ item: CaptureItem) throws -> UUID {
        let all = try snapshot()
        if all.contains(where: { $0.id == item.id }) { return item.id }
        if let url = item.url {
            guard CaptureItem.webURL(url.absoluteString) != nil else { throw LibraryError.emptyCapture }
            let identity = CaptureItem.identity(for: url)
            if var existing = all.first(where: { $0.url.map(CaptureItem.identity) == identity }) {
                let old = existing
                if let tags = item.tags, !tags.isEmpty {
                    existing.manualTags = KnowledgeIndex.tags((existing.manualTags ?? []) + tags)
                    existing.tags = KnowledgeIndex.tags(existing.tags + tags)
                }
                if existing.archived == true { existing.archived = false }
                let annotations = (existing.annotation ?? "").components(separatedBy: "\n\n")
                if !item.text.isEmpty, !annotations.contains(item.text) {
                    existing.annotation = (annotations.filter { !$0.isEmpty } + [item.text]).joined(separator: "\n\n")
                }
                if old != existing { try save(existing) }
                return existing.id
            }
        }
        guard item.url != nil || !item.text.isEmpty else { throw LibraryError.emptyCapture }
        let title = item.url.map { $0.lastPathComponent.removingPercentEncoding?.replacingOccurrences(of: "-", with: " ").nonEmpty ?? $0.host ?? "Web source" } ?? String(item.text.prefix(90)).components(separatedBy: .newlines)[0]
        var note = Note(id: item.id, title: title, summary: "", content: item.url == nil ? item.text : "", url: item.url,
                        category: item.url.map(KnowledgeIndex.category) ?? "Personal Note", dateCreated: item.date, dateModified: item.date)
        note.manualTags = item.tags.map(KnowledgeIndex.tags)
        note.tags = note.manualTags ?? []
        note.annotation = item.url == nil ? nil : item.text.nonEmpty
        note.captureStage = item.url == nil ? .extracted : .queued
        try save(note)
        return note.id
    }

    func importLibrary(_ data: Data) throws -> Int {
        let imported = try JSONDecoder().decode([Note].self, from: data)
        var current = try snapshot()
        let known = Set(current.map(\.id))
        var seen = known
        for note in imported where seen.insert(note.id).inserted { current.append(note) }
        try persist(current)
        return seen.count - known.count
    }

    func importRemote(_ incoming: [Note]) throws {
        var all = try snapshot()
        var positions = [UUID: Int]()
        for (index, note) in all.enumerated() { positions[note.id] = index }
        for var remote in incoming {
            guard let index = positions[remote.id] else {
                positions[remote.id] = all.count
                all.append(remote)
                continue
            }
            let local = all[index]
            if local.remote == remote.remote { continue }
            if let prior = local.remote, let candidate = remote.remote, prior.repository == candidate.repository, prior.path != candidate.path {
                // Older clients renamed files on edits. Prefer the latest revision, then a classified path.
                let oldRank = (local.dateModified, prior.path.contains("/general/") ? 0 : 1, prior.path)
                let newRank = (remote.dateModified, candidate.path.contains("/general/") ? 0 : 1, candidate.path)
                if oldRank >= newRank { continue }
            }
            if local.syncStatus != .synced {
                if try NoteMarkdown.encode(local) == NoteMarkdown.encode(remote) {
                    all[index].remote = remote.remote
                    all[index].syncStatus = .synced
                    continue
                }
                // Both copies remain recoverable. An explicit resolution chooses which to publish.
                all[index].syncStatus = .conflict
                if local.remote == nil { all[index].remote = remote.remote }
                continue
            }
            if remote.captureStage == nil {
                // Legacy exports omitted these research fields even when the device had them.
                remote.whatIsIt = remote.whatIsIt ?? local.whatIsIt
                remote.whyAdvantageous = remote.whyAdvantageous ?? local.whyAdvantageous
                if remote.keyInsights.isEmpty { remote.keyInsights = local.keyInsights }
                if remote.impactStatement.isEmpty { remote.impactStatement = local.impactStatement }
                if remote.potentialApplications.isEmpty { remote.potentialApplications = local.potentialApplications }
            }
            all[index] = remote
        }
        try persist(all)
    }

    func acknowledge(_ uploaded: Note, revision: RemoteRevision) throws {
        var all = try snapshot()
        guard let index = all.firstIndex(where: { $0.id == uploaded.id }) else { return }
        all[index].remote = revision
        if all[index].dateModified == uploaded.dateModified { all[index].syncStatus = .synced }
        try persist(all)
    }

    func resolveKeepingBoth(local snapshot: Note, remote: Note) throws {
        var all = try self.snapshot()
        guard let i = all.firstIndex(where: { $0.id == snapshot.id }), all[i] == snapshot else { throw LibraryError.changed }
        var copy = Note(title: snapshot.title + " (local copy)", summary: snapshot.summary, content: snapshot.content,
                        url: snapshot.url, tags: snapshot.tags, category: snapshot.category, whatIsIt: snapshot.whatIsIt,
                        whyAdvantageous: snapshot.whyAdvantageous, keyInsights: snapshot.keyInsights,
                        potentialApplications: snapshot.potentialApplications, impactStatement: snapshot.impactStatement,
                        dateCreated: snapshot.dateCreated)
        copy.manualTags = snapshot.manualTags
        copy.project = snapshot.project
        copy.projectID = snapshot.projectID
        copy.citations = snapshot.citations
        copy.researchSlot = snapshot.researchSlot
        copy.researchRequest = snapshot.researchRequest
        copy.isPinned = snapshot.isPinned
        copy.assessment = snapshot.assessment
        copy.annotation = snapshot.annotation
        copy.captureStage = snapshot.captureStage
        copy.archived = snapshot.archived
        all[i] = remote
        all.append(copy)
        try persist(all)
    }

    func applyBriefs(_ briefs: [String: WikiBrief], repository: String) throws {
        var all = try snapshot()
        for i in all.indices where all[i].remote?.repository == repository && all[i].syncStatus == .synced {
            let brief = all[i].remote.flatMap { briefs[$0.path] }
            all[i].wikiBrief = brief?.sourceSha == all[i].remote?.sha ? brief : nil
        }
        try persist(all)
    }

    func search(query: String) -> [Note] { KnowledgeIndex.search(fetchAll(), query: query) }
}


enum LibraryLocation {
    static func directory(_ name: String) -> URL {
        #if os(macOS)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotesApp", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        #else
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        #endif
    }
}
