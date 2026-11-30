import Foundation

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

enum KnowledgeIndex {
    static func category(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if host == "arxiv.org" || host.hasSuffix(".arxiv.org") || host == "openreview.net" || host == "doi.org" || url.pathExtension.lowercased() == "pdf" { return "Research Paper" }
        if host == "github.com", url.pathComponents.count == 3 { return "Code Repository" }
        if ["x.com", "twitter.com", "bsky.app", "www.linkedin.com", "www.reddit.com"].contains(host) { return "Post" }
        return "Article"
    }

    static func normalize(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    static func topics(_ note: Note) -> [String] {
        let generic: Set<String> = ["ai", "code", "article", "news", "general", "paper", "research", "github", "tutorial", "development", "documentation", "research paper", "code repository"]
        var tags = Set((note.tags + (note.wikiBrief?.topics ?? [])).map(normalize).filter { !$0.isEmpty && !generic.contains($0) })
        if tags.isEmpty {
            let title = normalize(note.title + " " + String(note.summary.prefix(500)))
            for (term, topic) in [("retrieval", "retrieval"), ("rag ", "retrieval"), ("agent", "agents"), ("reasoning", "reasoning"), ("embedding", "embeddings"), ("fine tun", "fine tuning"), ("inference", "inference"), ("vision", "computer vision"), ("transformer", "transformers"), ("language model", "language models"), ("llm", "language models")] where title.contains(term) {
                tags.insert(topic)
            }
        }
        tags.formUnion((note.manualTags ?? []).map(normalize).filter { !$0.isEmpty })
        if tags.isEmpty { tags.insert(normalize(note.category?.nonEmpty ?? "Unclassified")) }
        return tags.sorted()
    }

    static func tags(_ input: [String]) -> [String] {
        var seen = Set<String>()
        return input.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty && seen.insert(normalize($0)).inserted }
    }

    static func projectSources(_ project: Note, in notes: [Note]) -> [Note] {
        let keys = Set(project.tags.map(normalize))
        return notes.filter {
            $0.archived != true && $0.project == nil && ($0.projectID == project.id || !keys.isDisjoint(with: topics($0) + $0.tags.map(normalize)))
        }
    }

    static func pendingRequest(for project: Note, in notes: [Note]) -> UUID? {
        guard project.archived != true, let request = project.project?.requestID else { return nil }
        let finished = notes.contains {
            $0.projectID == project.id && $0.researchRequest.flatMap(UUID.init(uuidString:)) == request
        }
        return finished ? nil : request
    }

    static func groups(_ notes: [Note]) -> [String: [Note]] {
        var groups = [String: [Note]]()
        for note in notes where note.archived != true && note.project == nil {
            for topic in topics(note) { groups[topic, default: []].append(note) }
        }
        return groups
    }

    static func related(to note: Note, in notes: [Note]) -> [(Note, [String])] {
        let own = Set(topics(note))
        return notes.filter { $0.id != note.id && $0.archived != true && $0.project == nil }.compactMap { other in
            let shared = own.intersection(topics(other)).sorted()
            return shared.isEmpty ? nil : (other, shared)
        }.sorted { $0.1.count == $1.1.count ? $0.0.dateCreated > $1.0.dateCreated : $0.1.count > $1.1.count }
    }

    static func excerpt(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard text.count > limit else { return text }
        // Sample the middle and end as well as the introduction so evaluations and limitations can be seen.
        let separator = "\n[Excerpt omitted]\n"
        guard limit > separator.count * 2 + 3 else { return String(text.prefix(limit)) }
        let width = (limit - separator.count * 2) / 3
        let middle = text.index(text.startIndex, offsetBy: (text.count - width) / 2)
        return [String(text.prefix(width)), String(text[middle...].prefix(width)), String(text.suffix(width))].joined(separator: separator)
    }

    static func search(_ notes: [Note], query: String) -> [Note] {
        let terms = normalize(query).split(separator: " ").map(String.init)
        guard !terms.isEmpty else { return notes }
        return notes.compactMap { note -> (Note, Int)? in
            let title = normalize(note.title)
            let labels = normalize((topics(note) + note.tags + [note.category ?? "", note.url?.absoluteString ?? ""]).joined(separator: " "))
            let descriptions = [note.summary, note.annotation ?? "", note.whatIsIt ?? "", note.whyAdvantageous ?? "", note.potentialApplications, note.impactStatement]
            let evidence = (note.assessment?.evidence ?? []) + (note.assessment?.limitations ?? [])
            let wiki = note.wikiBrief
            let wikiText = [wiki?.summary ?? "", wiki?.whyKeep ?? "", wiki?.contribution ?? ""] + (wiki?.insights ?? [])
            let guide = note.assessment?.guide ?? wiki?.guide
            let actions = [guide?.problem, guide?.method, guide?.addedValue].compactMap { $0 } + (guide?.nextSteps ?? []) + (guide?.openQuestions ?? [])
            let saved = descriptions + note.keyInsights + evidence + actions
            let wikiEvidence = (wiki?.evidence ?? []) + (wiki?.limitations ?? [])
            let brief = normalize((saved + wikiText + wikiEvidence).joined(separator: " "))
            var body: String?
            var score = 0
            for term in terms {
                if title.contains(term) { score += 12 }
                else if labels.contains(term) { score += 8 }
                else if brief.contains(term) { score += 4 }
                else {
                    if body == nil { body = normalize(note.content) }
                    guard body?.contains(term) == true else { return nil }
                    score += 1
                }
            }
            return (note, score)
        }.sorted { $0.1 == $1.1 ? $0.0.dateCreated > $1.0.dateCreated : $0.1 > $1.1 }.map(\.0)
    }
}
