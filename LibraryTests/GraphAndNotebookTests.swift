import XCTest
@testable import NotesApp

final class GraphAndNotebookTests: XCTestCase {
    func testEverySharedTopicEdgeAndRecordedCitationCanBeExplored() throws {
        var papers = (0..<12).map { Note(title: "Source \($0)", summary: "", content: "", tags: ["hive"], category: "Research Paper") }
        var outside = Note(title: "Instrument calibration", summary: "", content: "", url: URL(string: "https://example.org/calibration"), category: "Documentation")
        outside.isPinned = true
        papers[0].citations = [.init(title: outside.title, url: outside.url!)]
        var archived = Note(title: "Retired", summary: "", content: "", tags: ["hive"])
        archived.archived = true
        let graph = ResearchGraph.build(papers + [archived, outside])
        XCTAssertEqual(graph.nodes.count, 13)
        XCTAssertEqual(graph.edges.count, 67)
        let paper = try XCTUnwrap(graph.nodes.firstIndex { $0.note.id == papers[0].id })
        let out = try XCTUnwrap(graph.nodes.firstIndex { $0.note.id == outside.id })
        let themes = graph.slice(.init(topic: "hive", relation: .topics))
        XCTAssertEqual(themes.nodes.count, 12)
        XCTAssertEqual(themes.edges.count, 66)
        let cited = graph.slice(.init(relation: .citations), neighborsOf: paper)
        XCTAssertEqual(Set(cited.nodes), Set([paper, out]))
        XCTAssertEqual(cited.edges.count, 1)
        XCTAssertTrue(cited.edges[0].explanation(from: paper).contains("Selected source cites this"))
        XCTAssertEqual(graph.slice(.init(pinned: true)).nodes, [out])
        let repeated = ResearchGraph.build(Array((papers + [outside]).reversed()))
        XCTAssertEqual(graph.communities.map(\.members), repeated.communities.map(\.members))
    }

    func testAnExplicitIdentifierLinksArxivRevisionsWithoutInventingACitation() {
        let primary = Note(title: "First result", summary: "", content: "", url: URL(string: "https://arxiv.org/pdf/1706.03762v3"))
        let later = Note(title: "Other finding", summary: "", content: "Related work mentions arXiv:1706.03762.")
        let graph = ResearchGraph.build([primary, later])
        XCTAssertEqual(graph.slice(.init(relation: .links)).edges.count, 1)
        XCTAssertTrue(graph.slice(.init(relation: .citations)).edges.isEmpty)
    }

    func testDistinctGroupsSourceWordingAndElasticEdges() throws {
        let shared = ["A lunar regolith spectrometer", "B lunar regolith mapping", "C lunar regolith measurements"]
        let lunar = shared.map { Note(title: $0, summary: "", content: "", tags: ["regolith"]) }
        let noise = ["Methods for calibration", "Radiative transport", "Oscillator"].map { Note(title: $0, summary: "", content: "", tags: ["instrumentation"]) }
        let graph = ResearchGraph.build(lunar + noise)
        XCTAssertEqual(graph.communities.count, 2)
        XCTAssertGreaterThan(graph.slice(.init(relation: .terms)).edges.count, 0)
        let slice = graph.slice(.init(topic: "regolith"))
        var motion = GraphMotion(graph: graph, slice: slice)
        let resting = motion.points
        let first = slice.nodes[0]
        motion.drag(first, to: .init(x: 0.1, y: 0.2))
        motion.step(holding: first)
        XCTAssertNotEqual(resting[1], motion.points[1])
        for _ in 0..<90 { motion.step(holding: nil) }
        XCTAssertEqual(motion.points[0].x, resting[0].x, accuracy: 0.005)
        XCTAssertEqual(motion.points[1].y, resting[1].y, accuracy: 0.005)
    }

    func testLegacyPaperNotebookExtractsApproachAndResultsFromTheAbstract() {
        let abstract = "Site navigation. Abstract: We test whether two encoders handle long inputs. We compare both encoders on paired inputs. We find that the second encoder reduces errors. The result depends on input length. We recommend testing at the expected input length. Submission history unrelated."
        let note = Note(title: "Long input encoders", summary: "A comparison of encoders.", content: abstract, category: "Research Paper")
        let page = SourceNotebook(note)
        XCTAssertEqual(page.steps.map(\.title), ["Problem", "Approach", "Reported result"])
        XCTAssertTrue(page.steps[1].text.contains("paired inputs"))
        XCTAssertTrue(page.limitations.contains { $0.contains("input length") })
        XCTAssertNotNil(page.sourceRecommendation)
        XCTAssertFalse(page.concepts.isEmpty)
    }

    func testVisualNotebookUsesAvailableEvidenceAndCanBeDisabled() throws {
        var source = Note(title: "Baseline", summary: "The original summary.", content: "", url: URL(string: "https://arxiv.org/abs/1706.03762"))
        source.annotation = "Personal bookmark"
        XCTAssertTrue(SourceNotebook.enabled(for: source, show: true, allSources: false))
        XCTAssertFalse(SourceNotebook.enabled(for: source, show: false, allSources: true))
        let initial = SourceNotebook(source)
        XCTAssertTrue(initial.steps.isEmpty)
        XCTAssertTrue(initial.evidence.isEmpty)
        let guide = ResearchGuide(problem: "High latency", method: "Batch similar queries", addedValue: "Lower median latency on the stated workload",
                                  nextSteps: ["Compare p95 with the same input."], openQuestions: ["Does the result hold at peak load?"])
        let analysis = NoteAnalysis(title: "A measured result", summary: "Two runs with the same input.", tags: ["batching"],
                                    evidence: ["Measured with fixed inputs"], limitations: ["One environment"], guide: guide)
        let reviewed = source.evaluated(with: analysis, text: "Evidence", model: "fixture")
        let revision = RemoteRevision(repository: "lab/research@main", path: "notes/source.md", sha: "1")
        let restored = try NoteMarkdown.decode(NoteMarkdown.encode(reviewed), revision: revision)
        let page = SourceNotebook(restored)
        XCTAssertEqual(page.steps.map(\.title), ["Problem", "Approach", "Added value"])
        XCTAssertEqual(page.evidence, analysis.evidence)
        XCTAssertEqual(page.nextSteps, guide.nextSteps)
        XCTAssertEqual(page.openQuestions, guide.openQuestions)
        XCTAssertEqual(restored.annotation, source.annotation)
        XCTAssertEqual(KnowledgeIndex.search([restored], query: "peak load").count, 1)
    }
}
