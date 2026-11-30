import Foundation

actor RepositoryManager {
    static let shared = RepositoryManager()
    private let client: GitHubClient
    private let store: NoteRepository
    private let configuration: () -> LibraryRemote
    private var inspected: [String: Set<String>] = [:]
    private var running: Task<Void, Error>?
    private var lastCatalog: (repository: String, sha: String, briefs: [String: WikiBrief])?

    init(client: GitHubClient = .shared, store: NoteRepository = .shared, configuration: @escaping () -> LibraryRemote = { .configured }) {
        self.client = client
        self.store = store
        self.configuration = configuration
    }

    func sync() async throws {
        if let running { return try await running.value }
        let task = Task { try await self.transfer(upload: true) }
        running = task
        defer { running = nil }
        try await task.value
    }

    func pull() async throws {
        if let running { return try await running.value }
        let task = Task { try await self.transfer(upload: false) }
        running = task
        defer { running = nil }
        try await task.value
    }

    func push() async throws { try await sync() }

    private func transfer(upload: Bool) async throws {
        let repo = configuration()
        let api = client.forTransfer()
        let files = try await api.tree(repo)
        let local = try await store.snapshot()
        let known = (inspected[repo.key] ?? []).union(local.compactMap { $0.remote }.filter { $0.repository == repo.key }.map { $0.path + ":" + $0.sha })
        let changed = files.filter { $0.type == "blob" && $0.path.hasPrefix("notes/") && $0.path.lowercased().hasSuffix(".md") && !known.contains($0.path + ":" + $0.sha) }
        // Checkpoint small batches so interrupted initial restores resume from the last successful batch.
        for start in stride(from: 0, to: changed.count, by: 6) {
            let batch = changed[start..<min(start + 6, changed.count)]
            let notes = try await withThrowingTaskGroup(of: Note.self) { group in
                for file in batch {
                    group.addTask { try await self.read(file, repo: repo, api: api) }
                }
                var result = [Note]()
                for try await note in group { result.append(note) }
                return result.sorted { $0.dateModified < $1.dateModified }
            }
            try await store.importRemote(notes)
            inspected[repo.key, default: []].formUnion(batch.map { $0.path + ":" + $0.sha })
        }
        if let file = files.first(where: { $0.path == "wiki/library/catalog.json" }) {
            if lastCatalog?.repository != repo.key || lastCatalog?.sha != file.sha {
                let data = try await api.readFile(file, in: repo)
                lastCatalog = (repo.key, file.sha, try JSONDecoder().decode([String: WikiBrief].self, from: data))
            }
            if let catalog = lastCatalog { try await store.applyBriefs(catalog.briefs, repository: repo.key) }
        }
        guard upload else { return }
        let all = try await store.snapshot()
        let pending = all.filter { $0.syncStatus == .pending || $0.syncStatus == .error }
        var foreign = false
        for note in pending {
            if let revision = note.remote, revision.repository != repo.key { foreign = true; continue }
            let path = note.remote?.path ?? "notes/sources/\(note.id.uuidString.lowercased()).md"
            let sha = try await api.put(NoteMarkdown.encode(note), path: path, expectedSHA: note.remote?.sha, message: "Save source: " + String(note.title.prefix(100)), in: repo)
            try await store.acknowledge(note, revision: .init(repository: repo.key, path: path, sha: sha))
        }
        if foreign { throw RepositoryError.foreignRepository }
        if all.contains(where: { $0.syncStatus == .conflict }) { throw RepositoryError.conflicted }
    }

    private func read(_ entry: GitEntry, repo: LibraryRemote, api: GitHubClient) async throws -> Note {
        let data = try await api.readFile(entry, in: repo)
        guard let markdown = String(data: data, encoding: .utf8) else { throw RepositoryError.invalidNote(entry.path) }
        return try NoteMarkdown.decode(markdown, revision: .init(repository: repo.key, path: entry.path, sha: entry.sha))
    }

    func keepBoth(_ note: Note) async throws {
        let repo = configuration()
        guard note.syncStatus == .conflict, let revision = note.remote, revision.repository == repo.key else { throw LibraryError.changed }
        guard let entry = try await client.tree(repo).first(where: { $0.path == revision.path }) else { throw GitHubError.http(404) }
        try await store.resolveKeepingBoth(local: note, remote: read(entry, repo: repo, api: client.forTransfer()))
    }

    @discardableResult
    func commitBackground(note: Note) async -> Bool {
        do { try await sync(); return await store.fetch(id: note.id)?.syncStatus == .synced }
        catch { return false }
    }

    func commitReleases(_ markdown: String) async throws {
        let repo = configuration()
        let file = try await client.tree(repo).first { $0.path == "releases.md" }
        _ = try await client.put(markdown, path: "releases.md", expectedSHA: file?.sha, message: "Update releases", in: repo)
    }

    func pullReleases() async throws -> String {
        let repo = configuration()
        guard let file = try await client.tree(repo).first(where: { $0.path == "releases.md" }) else { return "" }
        return String(decoding: try await client.readFile(file, in: repo), as: UTF8.self)
    }
}
