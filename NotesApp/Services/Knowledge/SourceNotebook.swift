import Foundation

struct SourceNotebook {
    struct Step: Identifiable {
        let title: String
        let text: String
        var id: String { title }
    }

    let summary: String
    let steps: [Step]
    let evidence: [String]
    let limitations: [String]
    let nextSteps: [String]
    let openQuestions: [String]
    let sourceRecommendation: String?
    let applications: String
    let concepts: [String]

    init(_ note: Note) {
        let wiki = note.displayedWikiBrief
        let guide = note.assessment?.guide ?? wiki?.guide
        let contribution = wiki?.contribution.nonEmpty ?? note.whatIsIt?.nonEmpty
        let value = wiki?.whyKeep.nonEmpty ?? note.whyAdvantageous?.nonEmpty
        summary = Self.shorten(wiki?.summary.nonEmpty ?? note.summary.nonEmpty ?? note.content, to: 340)
        let extract = SourceExtract(text: note.content.nonEmpty ?? note.summary)
        let question: String? = guide?.problem?.nonEmpty ?? extract.problem
        let method: String? = guide?.method?.nonEmpty ?? contribution ?? extract.method
        let savedValue: String? = guide?.addedValue?.nonEmpty ?? value ?? note.impactStatement.nonEmpty
        let outcome = savedValue ?? extract.results.first
        let candidates: [(String, String?)] = [("Problem", question), ("Approach", method),
                                               (savedValue == nil ? "Reported result" : "Added value", outcome)]
        var seen = Set<String>()
        steps = candidates.compactMap { heading, content -> Step? in
            guard let content, seen.insert(KnowledgeIndex.normalize(content)).inserted else { return nil }
            return Step(title: heading, text: Self.shorten(content, to: 235))
        }
        let facts = note.assessment?.evidence ?? wiki?.evidence ?? []
        let shown = Set(candidates.compactMap { $0.1 })
        let savedLimits = note.assessment?.limitations ?? wiki?.limitations ?? []
        let limits = savedLimits.isEmpty ? extract.limitations : savedLimits
        let extracts = extract.results.filter { !shown.contains($0) && !limits.contains($0) }
        evidence = (facts.isEmpty ? extracts : facts).map { Self.shorten($0, to: 225) }
        limitations = limits.map { Self.shorten($0, to: 225) }
        nextSteps = (guide?.nextSteps ?? []).map { Self.shorten($0, to: 225) }
        openQuestions = (guide?.openQuestions ?? []).map { Self.shorten($0, to: 225) }
        sourceRecommendation = extract.recommendation.map { Self.shorten($0, to: 225) }
        applications = Self.shorten(note.potentialApplications, to: 225)
        let tags = KnowledgeIndex.topics(note).filter { $0 != KnowledgeIndex.normalize(note.category ?? "") }
        concepts = extract.concepts(title: note.title, startingWith: tags)
    }

    var finding: String? {
        steps.first { $0.title == "Reported result" || $0.title == "Added value" }?.text
    }
    var reportedMeasure: String? {
        let pattern = #"(?i)(?<![A-Za-z0-9.])\d+(?:\.\d+)?(?:\s*(?:to|–|—|--|-)\s*\d+(?:\.\d+)?)?\s*(?:percentage points?|points?\b|\\?%|milliseconds?\b|seconds?\b|hours?\b|times\b|×)"#
        for sentence in evidence {
            if let range = sentence.range(of: pattern, options: .regularExpression) {
                return String(sentence[range]).replacingOccurrences(of: "\\\\%", with: "%")
            }
        }
        return nil
    }

    static func shorten(_ text: String, to limit: Int) -> String {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.count > limit else { return clean }
        let prefix = clean.prefix(limit)
        if let sentence = prefix.range(of: ". ", options: .backwards), prefix[..<sentence.lowerBound].count > limit / 2 {
            return String(prefix[...sentence.lowerBound])
        }
        return String(prefix.prefix(upTo: prefix.lastIndex(of: " ") ?? prefix.endIndex)) + "…"
    }

    static func enabled(for note: Note, show: Bool, allSources: Bool) -> Bool {
        guard show, note.project == nil else { return false }
        return allSources || note.category?.lowercased() == "research paper" || note.url.map(KnowledgeIndex.category) == "Research Paper"
    }
}
