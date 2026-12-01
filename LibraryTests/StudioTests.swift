import XCTest
@testable import NotesApp

final class StudioTests: XCTestCase {
    func testFitZoomAndExtremePansKeepSourcesOnScreenAtPhoneAndWindowSizes() {
        let nodes = [CGPoint(x: 0.04, y: 0.81), CGPoint(x: 0.85, y: 0.14), CGPoint(x: 0.50, y: 0.52)]
        for size in [CGSize(width: 290, height: 190), CGSize(width: 370, height: 415), CGSize(width: 960, height: 320)] {
            let view = GraphViewport(size: size, bounds: GraphViewport.bounds(of: nodes))
            for n in nodes {
                let p = view.screen(n, scale: 1, pan: .zero)
                XCTAssertGreaterThan(p.x, 10); XCTAssertLessThan(p.x, size.width - 10)
                XCTAssertGreaterThan(p.y, 10); XCTAssertLessThan(p.y, size.height - 10)
            }
            let anchor = view.screen(nodes[1], scale: 1, pan: .zero)
            let pivot = view.zoomPan(from: 1, to: 4, pan: .zero, anchor: anchor)
            let after = view.screen(nodes[1], scale: 4, pan: pivot)
            XCTAssertEqual(anchor.x, after.x, accuracy: 0.001)
            XCTAssertEqual(view.point(at: after, scale: 4, pan: pivot).y, nodes[1].y, accuracy: 0.0001)
            for displacement: CGFloat in [-5000, 5000] {
                let limited = view.bounded(CGSize(width: displacement, height: -displacement), scale: 4, points: nodes)
                XCTAssertTrue(nodes.contains { view.plot.insetBy(dx: -0.01, dy: -0.01).contains(view.screen($0, scale: 4, pan: limited)) })
            }
            let lone = GraphViewport(size: size, bounds: GraphViewport.bounds(of: [nodes[0]]))
            XCTAssertEqual(lone.screen(nodes[0], scale: 1, pan: .zero).x, size.width/2, accuracy: 0.01)
        }
    }

    func testSearchCombinesPhrasesMultiWordTagsAndSourceEvidence() throws {
        var paper = Note(title: "Café measurements", summary: "Paired measurements.", content: "", tags: ["hive", "Dense retrieval"], category: "Research Paper")
        paper.isPinned = true
        paper = paper.evaluated(with: NoteAnalysis(title: paper.title, summary: paper.summary, tags: paper.tags, evidence: ["Recall increased in the blind trial."]), text: "", model: "fixture")
        let other = Note(title: "A blind and separate trial", summary: "", content: "", tags: ["hive"], category: "Research Paper")
        let engine = LibrarySearch([paper, other])
        let precise = engine.find(.init(query: #"#hive #"dense retrieval" "blind trial" cafe"#, kind: "Research Paper", tags: ["hive"], pinned: true))
        XCTAssertEqual(precise.map(\.id), [paper.id]); XCTAssertEqual(precise[0].field, "Evidence")
        XCTAssertTrue(try XCTUnwrap(precise[0].snippet).contains("blind trial"))
        XCTAssertEqual(engine.find(.init(query: "\"blind trial\"")).count, 1)
        XCTAssertEqual(engine.find(.init(query: "blind trial")).count, 2)
        XCTAssertEqual(engine.facets(archived: false).tags["hive"], 2)
        XCTAssertTrue(engine.find(.init(query: "trial", tags: ["missing"])).isEmpty)
    }

    func testIllustrationRequestUsesSourceEvidenceAndSavesOnlyCurrentArtwork() async throws {
        var source = Note(title: "Reranking study", summary: "We compare two methods.", content: "We find an improvement of 5 to 29 points on the same retrieval task.")
        source = source.evaluated(with: .init(title: source.title, summary: source.summary, tags: [], evidence: ["Observed gains of 5 to 29 points."]), text: source.content, model: "fixture")
        XCTAssertEqual(SourceNotebook(source).reportedMeasure, "5 to 29 points")
        let brief = IllustrationBrief(source)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ImageReply.self]
        let session = URLSession(configuration: config)
        let art = try await NotebookIllustration.generate(brief, key: "fake-unit-test-key", model: "fixture-image", session: session)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try art.save(for: source.id, directory: dir)
        XCTAssertEqual(NotebookIllustration.read(for: source.id, revision: brief.fingerprint, directory: dir)?.id, art.id)
        XCTAssertNil(NotebookIllustration.read(for: source.id, revision: "edited", directory: dir))
        do {
            _ = try await NotebookIllustration.generate(brief, key: "fake-unit-test-key", model: "quota", session: session)
            XCTFail("Expected quota failure")
        } catch { XCTAssertTrue(error.localizedDescription.lowercased().contains("quota")) }
        XCTAssertEqual(NotebookIllustration.read(for: source.id, revision: brief.fingerprint, directory: dir)?.id, art.id)
    }
}

private final class ImageReply: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(url.host, "generativelanguage.googleapis.com")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-goog-api-key"), "fake-unit-test-key")
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 2048)
            while true { let n = stream.read(&buffer, maxLength: buffer.count); if n <= 0 { break }; data.append(buffer, count: n) }
        }
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("5 to 29 points"))
        let quota = url.path.contains("quota")
        let bytes = Data(#"{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"image/png","data":"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jWe8AAAAASUVORK5CYII="}}]}}]}"#.utf8)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: quota ? 429 : 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: quota ? Data() : bytes)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
