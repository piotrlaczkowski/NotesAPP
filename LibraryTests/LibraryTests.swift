import XCTest
@testable import NotesApp

final class LibraryTests: XCTestCase {
    private var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    func testBurstCaptureRecoveryAndArchive() async throws {
        let repo = NoteRepository(directory: directory)
        let inbox = directory.appendingPathComponent("inbox")
        for i in 1...8 { try CaptureInbox.enqueue(.init(url: nil, text: "Notebook \(i)"), in: inbox) }
        let files = try CaptureInbox.files(in: inbox)
        XCTAssertEqual(files.count, 8)
        for file in files {
            let item = try JSONDecoder().decode(CaptureItem.self, from: Data(contentsOf: file))
            _ = try await repo.capture(item)
            _ = try await repo.capture(item)
        }
        let url = URL(string: "https://example.org/paper?x=1&utm_source=email")!
        let id = try await repo.capture(.init(url: url))
        let duplicate = try await repo.capture(.init(url: URL(string: "https://example.org/paper?x=1"), text: "Compare with baselines"))
        XCTAssertEqual(duplicate, id)
        let restarted = NoteRepository(directory: directory)
        let all = try await restarted.snapshot()
        XCTAssertEqual(all.count, 9)
        var note = try XCTUnwrap(all.first { $0.id == id })
        XCTAssertEqual(note.annotation, "Compare with baselines")
        note.archived = true
        try await restarted.save(note)
        let active = await restarted.fetchAll()
        XCTAssertEqual(active.count, 8)
        let restored = try await restarted.capture(.init(url: url))
        XCTAssertEqual(restored, id)
        let pending = await restarted.pendingCount()
        XCTAssertEqual(pending, 9)
    }

    func testCorruptLibraryCannotBeOverwritten() async throws {
        let file = directory.appendingPathComponent("notes.json")
        let bytes = Data("damaged legacy database".utf8)
        try bytes.write(to: file)
        let store = NoteRepository(directory: directory)
        do { _ = try await store.capture(.init(url: nil, text: "test")); XCTFail("Expected read failure") } catch { }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testMarkdownRoundTripAndLegacyIdentity() throws {
        var note = Note(title: "Citations: \"A, B\"", summary: "First\nsecond", content: "# Source\n---\n## Content\n∑  ", url: URL(string: "https://example.org/repo"), tags: ["analysis, tools", "检索"], category: "Code Repository", whatIsIt: "Method", whyAdvantageous: "Use", keyInsights: ["Match", "Limit"], potentialApplications: "Measure", impactStatement: "Evidence")
        note.annotation = "Annotation\n---\nnew line"
        note.captureStage = .enriched
        let rev = RemoteRevision(repository: "lab/research@main", path: "notes/a.md", sha: "1")
        let saved = try NoteMarkdown.encode(note)
        let read = try NoteMarkdown.decode(saved, revision: rev)
        XCTAssertEqual(try NoteMarkdown.encode(read), saved)
        XCTAssertEqual(read.content, note.content)
        XCTAssertEqual(read.annotation, note.annotation)
        XCTAssertEqual(read.tags, note.tags)
        let legacy = "---\ntitle: Old\ntags: [paper, reasoning]\n---\n# Old\n\n## Summary\n\nThis is the abstract.\n\n**Category:** Paper\n\n## Content\n\nRaw body"
        let old = try NoteMarkdown.decode(legacy, revision: rev)
        XCTAssertEqual(old.id, try NoteMarkdown.decode(legacy, revision: rev).id)
        XCTAssertEqual(old.content, "Raw body")
        XCTAssertEqual(old.summary, "This is the abstract.")
        XCTAssertEqual(old.tags, ["paper", "reasoning"])
    }

    func testDataSurvivesConcurrentCapturesAndStaleUpload() async throws {
        let store = NoteRepository(directory: directory)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<18 { group.addTask { _ = try await store.capture(.init(url: nil, text: "Source \(i)")) } }
            try await group.waitForAll()
        }
        let all = try await store.snapshot()
        XCTAssertEqual(all.count, 18)
        let original = all[0]
        var edit = original
        edit.whyAdvantageous = "My new conclusion"
        try await store.save(edit)
        let revision = RemoteRevision(repository: "r", path: "notes/a.md", sha: "A")
        try await store.acknowledge(original, revision: revision)
        let after = await store.fetch(id: edit.id)
        XCTAssertEqual(after?.whyAdvantageous, "My new conclusion")
        XCTAssertEqual(after?.syncStatus, .pending)
        var remote = original
        remote.remote = .init(repository: "r", path: "notes/a.md", sha: "B")
        remote.syncStatus = .synced
        try await store.importRemote([remote])
        let conflicting = await store.fetch(id: edit.id)
        XCTAssertEqual(conflicting?.syncStatus, .conflict)
        try await store.resolveKeepingBoth(local: try XCTUnwrap(conflicting), remote: remote)
        let recovered = try await NoteRepository(directory: directory).snapshot()
        XCTAssertEqual(recovered.count, 19)
        XCTAssertTrue(recovered.contains { $0.whyAdvantageous == "My new conclusion" && $0.syncStatus == .pending })
    }

    func testSearchAndTopics() {
        let a = Note(title: "Article A", summary: "", content: "exact source evidence", tags: ["Dense-Retrieval"], whyAdvantageous: "Evaluate recall")
        let b = Note(title: "Paper B", summary: "", content: "", tags: ["dense retrieval"])
        XCTAssertEqual(KnowledgeIndex.related(to: a, in: [a, b]).first?.0.id, b.id)
        XCTAssertEqual(KnowledgeIndex.search([a, b], query: "recall evidence").map(\.id), [a.id])
        XCTAssertTrue(KnowledgeIndex.search([a, b], query: "zyxwv").isEmpty)
    }

    func testProjectAndManualTagsSurviveCaptureAndSync() async throws {
        let store = NoteRepository(directory: directory)
        let url = URL(string: "https://example.org/hive")!
        let id = try await store.capture(.init(url: url, tags: ["hive", "Hive"]))
        _ = try await store.capture(.init(url: url, tags: ["Orchestration"]))
        let found = await store.fetch(id: id)
        let source = try XCTUnwrap(found)
        XCTAssertEqual(source.manualTags, ["hive", "Orchestration"])
        var project = Note(title: "Hive", summary: "Find coordination studies", content: "", tags: ["HIVE"], category: "Research Project")
        project.project = ResearchProject(question: project.summary, cadence: .weekly, discover: true, requestID: UUID(), searchQuery: "agent coordination")
        let revision = RemoteRevision(repository: "lab/research@main", path: "notes/project.md", sha: "1")
        let decoded = try NoteMarkdown.decode(NoteMarkdown.encode(project), revision: revision)
        XCTAssertEqual(decoded.project, project.project)
        XCTAssertEqual(KnowledgeIndex.projectSources(decoded, in: [source, decoded]).map(\.id), [id])
        var report = Note(title: "Hive report", summary: "", content: "Findings [1]", category: "Research Brief")
        report.projectID = project.id
        report.citations = [.init(title: "Evidence", url: url)]
        report.researchSlot = "weekly-2026-11-23"
        XCTAssertEqual(KnowledgeIndex.pendingRequest(for: project, in: [report]), project.project?.requestID)
        report.researchRequest = project.project?.requestID?.uuidString.lowercased()
        XCTAssertNil(KnowledgeIndex.pendingRequest(for: project, in: [report]))
        report.archived = true
        XCTAssertNil(KnowledgeIndex.pendingRequest(for: project, in: [report]))
        report.archived = false
        let restored = try NoteMarkdown.decode(NoteMarkdown.encode(report), revision: revision)
        XCTAssertEqual(restored.citations, report.citations)
        XCTAssertEqual(restored.researchSlot, report.researchSlot)
        XCTAssertEqual(KnowledgeIndex.projectSources(project, in: [restored]).count, 1)
    }

    func testAIReviewIsAProposalAndPreservesPinsAnnotationsAndEvidenceOnSync() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let mock = URLSession(configuration: config)
        let service = IntegratedGeminiService(apiKey: "fixture", modelName: "test-model", session: mock)
        let text = "Introduction " + String(repeating: "m", count: 800) + " final evaluation"
        let selection = KnowledgeIndex.excerpt(text, limit: 150)
        XCTAssertLessThanOrEqual(selection.count, 150)
        XCTAssertTrue(selection.hasPrefix("Introduction"))
        XCTAssertTrue(selection.hasSuffix("final evaluation"))
        let response = NoteAnalysis(title: "Revised paper", summary: "A measured improvement.", tags: ["retrieval"],
                                    category: "Research Paper", whyAdvantageous: "Compare with baselines.",
                                    evidence: ["Recall was measured on the held-out split."], limitations: ["A single dataset."])
        FixtureProtocol.handle = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fixture")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.host, "generativelanguage.googleapis.com")
            let raw = String(decoding: try JSONEncoder().encode(response), as: UTF8.self)
            let document = ["candidates": [["content": ["parts": [["thought": true, "text": "internal"], ["text": raw]]]]]]
            return (200, try JSONSerialization.data(withJSONObject: document))
        }
        defer { FixtureProtocol.handle = nil }
        let store = NoteRepository(directory: directory)
        var original = Note(title: "Saved paper", summary: "My first description", content: "Earlier extract",
                            url: URL(string: "https://example.org/paper"), tags: ["Hive"], category: "Research Paper")
        original.annotation = "Discuss with the team"
        original.manualTags = ["Hive"]
        original.isPinned = true
        original.captureStage = .curated
        try await store.save(original)
        let analysis = try await service.analyzeContent(content: text, metadata: nil, characterLimit: 150)
        let proposed = original.evaluated(with: analysis, text: text, model: service.currentModelName)
        let untouched = await store.fetch(id: original.id)
        XCTAssertEqual(untouched?.summary, original.summary)
        XCTAssertEqual(untouched?.content, original.content)
        try await store.save(proposed)
        let revision = RemoteRevision(repository: "lab/research@main", path: "notes/source.md", sha: "1")
        let wire = try NoteMarkdown.decode(NoteMarkdown.encode(proposed), revision: revision)
        XCTAssertEqual(wire.isPinned, true)
        XCTAssertEqual(wire.annotation, original.annotation)
        XCTAssertEqual(wire.tags, ["Hive", "retrieval"])
        XCTAssertEqual(wire.content, text)
        XCTAssertEqual(wire.assessment, proposed.assessment)
        XCTAssertEqual(wire.assessment?.limitations, response.limitations)
        XCTAssertEqual(KnowledgeIndex.search([wire], query: "held-out").map(\.id), [wire.id])
        do { try await store.save(proposed); XCTFail("Stale review overwrote a newer revision") } catch LibraryError.changed { }
        FixtureProtocol.handle = { _ in (429, Data()) }
        do { _ = try await service.analyzeContent(content: text, metadata: nil); XCTFail("Expected provider error") } catch { }
        let saved = await store.fetch(id: original.id)
        XCTAssertEqual(saved?.summary, response.summary)
    }

    func testSyncFailureRestartAndRestoreThroughGitHubTransport() async throws {
        let data = GitHubFixture()
        FixtureProtocol.handle = { request in try data.reply(to: request) }
        defer { FixtureProtocol.handle = nil }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FixtureProtocol.self]
        let client = GitHubClient(session: URLSession(configuration: config), authorization: { "Bearer fixture" })
        let remote = LibraryRemote(owner: "researcher", name: "papers", branch: "research/test")
        let store = NoteRepository(directory: directory)
        let id = try await store.capture(.init(url: nil, text: "A dated research observation"))
        let manager = RepositoryManager(client: client, store: store, configuration: { remote })
        data.failWrite = true
        do { try await manager.sync(); XCTFail("Expected failed upload") } catch {}
        let afterFailure = await store.fetch(id: id)
        XCTAssertEqual(afterFailure?.syncStatus, .pending)
        data.failWrite = false
        let restarted = NoteRepository(directory: directory)
        let retry = RepositoryManager(client: client, store: restarted, configuration: { remote })
        try await retry.sync()
        let afterRetry = await restarted.fetch(id: id)
        XCTAssertEqual(afterRetry?.syncStatus, .synced)
        let fresh = NoteRepository(directory: directory.appendingPathComponent("second-device"))
        let second = RepositoryManager(client: client, store: fresh, configuration: { remote })
        try await second.pull()
        let restored = await fresh.fetch(id: id)
        XCTAssertEqual(restored?.content, "A dated research observation")
        var edited = try XCTUnwrap(restored)
        edited.impactStatement = "Evidence for my project"
        try await fresh.save(edited)
        try await second.sync()
        XCTAssertEqual(data.writes, 2)
        XCTAssertEqual(data.files.count, 1)
        try await retry.pull()
        let roundTrip = await restarted.fetch(id: id)
        XCTAssertEqual(roundTrip?.impactStatement, edited.impactStatement)
    }
}

private final class FixtureProtocol: URLProtocol {
    static var handle: ((URLRequest) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (code, data) = try Self.handle!(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

private final class GitHubFixture {
    var files: [String: (sha: String, data: String)] = [:]
    var writes = 0
    var failWrite = false
    func reply(to request: URLRequest) throws -> (Int, Data) {
        let path = request.url!.path
        let result: Any
        if path.contains("/git/trees/") {
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache")
            result = ["truncated": false, "tree": files.map { ["type": "blob", "path": $0.key, "sha": $0.value.sha] }] as [String: Any]
        } else if path.contains("/git/blobs/"), let file = files.values.first(where: { $0.sha == request.url!.lastPathComponent }) {
            result = ["encoding": "base64", "content": file.data]
        } else if request.httpMethod == "PUT" {
            if failWrite { return (503, Data()) }
            var bytes = request.httpBody ?? Data()
            if bytes.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                var count = stream.read(&buffer, maxLength: buffer.count)
                while count > 0 {
                    bytes.append(contentsOf: buffer.prefix(count))
                    count = stream.read(&buffer, maxLength: buffer.count)
                }
            }
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: String])
            XCTAssertEqual(body["branch"], "research/test")
            let key = path.components(separatedBy: "/contents/").last!
            guard files[key]?.sha == body["sha"] else { return (409, Data()) }
            writes += 1
            files[key] = (String(writes), try XCTUnwrap(body["content"]))
            result = ["content": ["sha": String(writes)]]
        } else { return (404, Data()) }
        return (200, try JSONSerialization.data(withJSONObject: result))
    }
}
