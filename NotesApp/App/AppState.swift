import SwiftUI
import Combine

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var notes: [Note] = []
    @Published private(set) var isOnline = true
    @Published private(set) var syncInProgress = false
    @Published var storageIssue: String?
    @Published var syncMessage: String?
    @Published var analysisIssue: String?
    @Published var pendingNoteAnalysis: NoteAnalysis?
    @Published var colorScheme: ColorScheme?
    @Published var showingCapture = false
    @Published var section = ContentView.Section.library
    @Published var graphTopic = ""
    @Published var searching = false
    @Published var tagFilter = ""
    var captureTags: [String] = []

    func openCapture(tags: [String] = []) {
        captureTags = tags
        showingCapture = true
    }
    private let store = NoteRepository.shared
    private var observers = Set<AnyCancellable>()
    private var processing = false
    private var draining = false
    private var resuming = false
    private var lastAttempt = [UUID: Date]()
    private var syncRequested = false
    private var lastSync = Date.distantPast

    init() {
        UserDefaults.standard.register(defaults: ["githubOwner": "piotrlaczkowski", "githubRepo": "LibrarianAPP", "githubBranch": "main", "autoSyncEnabled": true, "syncInterval": 15, "appearance": 2])
        let notifications = NotificationCenter.default
        notifications.publisher(for: NoteRepository.notesDidChangeNotification).debounce(for: .milliseconds(90), scheduler: DispatchQueue.main).sink { [weak self] _ in
            Task { await self?.reload() }
        }.store(in: &observers)
        notifications.publisher(for: UserDefaults.didChangeNotification).debounce(for: .milliseconds(300), scheduler: DispatchQueue.main).sink { [weak self] _ in
            self?.applyTheme()
        }.store(in: &observers)
        NetworkMonitor.shared.$isConnected.removeDuplicates().sink { [weak self] connected in
            self?.isOnline = connected
            if connected, self?.lastSync != .distantPast { Task { await self?.resume() } }
        }.store(in: &observers)
        NetworkMonitor.shared.startMonitoring()
        applyTheme()
    }

    private func applyTheme() {
        switch UserDefaults.standard.integer(forKey: "appearance") {
        case 0: colorScheme = .light
        case 1: colorScheme = .dark
        default: colorScheme = nil
        }
    }

    func reload() async {
        do {
            let loaded = try await store.snapshot().sorted { $0.dateCreated > $1.dateCreated }
            if loaded != notes { notes = loaded }
        }
        catch { storageIssue = error.localizedDescription }
    }

    @discardableResult
    func capture(_ item: CaptureItem) async throws -> UUID {
        let id = try await store.capture(item)
        await reload()
        Task { await autoSync(force: true) }
        Task { await enrichPending() }
        return id
    }

    func resume() async {
        guard !resuming else { return }
        resuming = true
        defer { resuming = false }
        await reload()
        await drainInbox()
        async let sync: Void = autoSync()
        await enrichPending()
        await sync
    }

    func drainInbox() async {
        #if os(iOS)
        guard !draining else { return }
        draining = true
        defer { draining = false }
        do {
            let dir = try CaptureInbox.sharedDirectory()
            for file in try CaptureInbox.files(in: dir) {
                do {
                    let capture = try JSONDecoder().decode(CaptureItem.self, from: Data(contentsOf: file))
                    try await store.capture(capture)
                    try FileManager.default.removeItem(at: file)
                } catch { storageIssue = error.localizedDescription }
            }
            // Migrate old single-slot shares only after the new store confirms the write.
            if let d = UserDefaults(suiteName: CaptureInbox.group) {
                if let text = d.string(forKey: "pendingURLToAnalyze"), let url = CaptureItem.webURL(text) {
                    try await store.capture(CaptureItem(url: url))
                    d.removeObject(forKey: "pendingURLToAnalyze")
                }
                if let data = d.data(forKey: "pendingNote") {
                    let note = try JSONDecoder().decode(Note.self, from: data)
                    if await store.fetch(id: note.id) == nil { try await store.save(note) }
                    d.removeObject(forKey: "pendingNote")
                }
            }
        } catch { storageIssue = error.localizedDescription }
        #endif
    }

    func autoSync(force: Bool = false) async {
        let d = UserDefaults.standard
        guard isOnline, d.bool(forKey: "autoSyncEnabled"),
              force || Date().timeIntervalSince(lastSync) >= Double(max(1, d.integer(forKey: "syncInterval"))) * 60 else { return }
        await sync()
    }

    func sync() async {
        guard !syncInProgress else { syncRequested = true; return }
        syncInProgress = true
        lastSync = Date()
        defer { syncInProgress = false }
        repeat {
            syncRequested = false
            do {
                try await RepositoryManager.shared.sync()
                syncMessage = "Up to date on GitHub"
            } catch { syncMessage = error.localizedDescription }
        } while syncRequested
        await reload()
    }

    func generateBrief(for source: Note) async throws {
        guard UserDefaults.standard.bool(forKey: "useGemini"), !KeychainHelper.geminiKey.isEmpty else {
            throw LLMError(message: "Save a Gemini key in Settings to generate a research brief.")
        }
        if source.captureStage == nil {
            var note = source
            note.captureStage = .extracted
            try await store.save(note)
        }
        await retry(source.id)
    }

    func retry(_ id: UUID) async {
        lastAttempt[id] = nil
        analysisIssue = nil
        await enrichPending()
    }

    func enrichPending() async {
        guard isOnline, !processing else { return }
        processing = true
        defer { processing = false }
        var processed = Set<UUID>()
        var changed = false
        let config = UserDefaults.standard
        let key = config.bool(forKey: "useGemini") ? KeychainHelper.geminiKey : ""
        let gemini = key.isEmpty ? nil : IntegratedGeminiService(apiKey: key, modelName: config.string(forKey: "geminiModelName")?.nonEmpty ?? "gemini-flash-latest")
        while let source = await store.fetchAll().first(where: {
            !processed.contains($0.id) && $0.syncStatus != .conflict && Date().timeIntervalSince(lastAttempt[$0.id] ?? .distantPast) > 300 &&
            ($0.needsExtraction || ($0.captureStage == .extracted && gemini != nil && $0.wikiBrief?.model == nil))
        }) {
            processed.insert(source.id)
            lastAttempt[source.id] = Date()
            var note = source
            var metadata: ContentMetadata?
            do {
                if note.needsExtraction, let url = note.url {
                    let extracted = try await URLContentExtractor.shared.extractContentWithMetadata(from: url)
                    metadata = extracted.metadata
                    let raw = extracted.content.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !raw.isEmpty else { throw ContentExtractionError.invalidData }
                    note.content = String(raw.prefix(180_000))
                    if note.captureStage == .queuedEdited { note.captureStage = .curated }
                    else {
                        note.title = metadata?.openGraphTitle?.nonEmpty ?? metadata?.pageTitle?.nonEmpty ?? note.title
                        note.summary = String((metadata?.openGraphDescription?.nonEmpty ?? metadata?.metaDescription?.nonEmpty ?? raw).prefix(440))
                        note.tags = KnowledgeIndex.tags((note.manualTags ?? []) + Array((metadata?.keywords ?? []).prefix(8)))
                        note.captureStage = .extracted
                    }
                    try await store.save(note)
                    changed = true
                    guard let saved = await store.fetch(id: note.id) else { continue }
                    note = saved
                }
                if let gemini, note.captureStage == .extracted {
                    let analysis = try await gemini.analyzeContent(content: [note.title, note.url?.absoluteString ?? "", note.content].joined(separator: "\n"), metadata: metadata)
                    guard let title = analysis.title.nonEmpty else { throw LLMError(message: "Gemini returned an empty title.") }
                    note.title = title
                    note.summary = analysis.summary
                    note.tags = KnowledgeIndex.tags((note.manualTags ?? []) + analysis.tags)
                    if note.url != nil { note.category = analysis.category ?? note.category }
                    note.whatIsIt = analysis.whatIsIt
                    note.whyAdvantageous = analysis.whyAdvantageous
                    note.keyInsights = analysis.keyInsights
                    note.potentialApplications = analysis.potentialApplications
                    note.impactStatement = analysis.impactStatement
                    note.captureStage = .enriched
                    try await store.save(note)
                    changed = true
                }
            } catch { analysisIssue = "\(note.title): \(error.localizedDescription)" }
        }
        if changed { await reload(); await autoSync(force: true) }
    }
}
