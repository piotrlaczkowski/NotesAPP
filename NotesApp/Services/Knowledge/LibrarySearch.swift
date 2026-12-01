import Foundation

struct LibrarySearch {
    enum Order: String, CaseIterable { case relevant = "Relevance", newest = "Newest", title = "Title" }
    struct Filters: Equatable {
        var query = ""
        var kind = ""
        var tags = Set<String>()
        var pinned = false
        var archive = false
        var order = Order.relevant
        var restricted: Bool { !query.isEmpty || !kind.isEmpty || !tags.isEmpty || pinned }
    }
    struct Hit: Identifiable {
        let note: Note
        var id: UUID { note.id }
        var field: String?
        var snippet: String?
    }
    struct Query {
        var terms = [String]()
        var tags = Set<String>()
        private static let scanner = try! NSRegularExpression(pattern: ##"#"[^"]+"|"[^"]+"|[^\s]+"##)
        init(_ text: String) {
            let lexemes = Self.scanner.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text) }
            for match in lexemes {
                var word = String(text[match])
                let tag = word.hasPrefix("#")
                if tag { word.removeFirst() }
                let quoted = word.hasPrefix("\"") && word.hasSuffix("\"")
                let cleaned = KnowledgeIndex.normalize(word)
                guard !cleaned.isEmpty else { continue }
                if tag { tags.insert(cleaned) }
                else if quoted { terms.append(cleaned) }
                else { terms.append(contentsOf: cleaned.split(separator: " ").map(String.init)) }
            }
        }
    }

    private struct Field {
        let label, raw, normalized: String
        let weight: Int
        init(_ label: String, _ raw: String, _ weight: Int) {
            self.label = label; self.raw = raw; self.weight = weight
            normalized = KnowledgeIndex.normalize(raw)
        }
    }
    private struct Document {
        let note: Note
        let tags: Set<String>
        let fields: [Field]
        init(_ note: Note) {
            self.note = note
            tags = Set((KnowledgeIndex.topics(note) + note.tags.map(KnowledgeIndex.normalize)).filter { !$0.isEmpty })
            let wiki = note.displayedWikiBrief
            let guide = note.assessment?.guide ?? wiki?.guide
            func join(_ values: [String?]) -> String { values.compactMap { $0?.nonEmpty }.joined(separator: "\n") }
            fields = [
                Field("Title", note.title, 14),
                Field("Tags", tags.sorted().joined(separator: " · "), 11),
                Field("Annotation", note.annotation ?? "", 10),
                Field("Source", join([note.category, note.url?.absoluteString]), 8),
                Field("Contribution", join([note.whatIsIt, wiki?.contribution, guide?.addedValue, note.whyAdvantageous, wiki?.whyKeep, note.impactStatement]), 7),
                Field("Evidence", ((note.assessment?.evidence ?? []) + (wiki?.evidence ?? [])).joined(separator: "\n"), 7),
                Field("Summary", join([note.summary, wiki?.summary]) + "\n" + (note.keyInsights + (wiki?.insights ?? [])).joined(separator: "\n"), 6),
                Field("Research guide", join([guide?.problem, guide?.method, note.potentialApplications]) + "\n" + ((guide?.nextSteps ?? []) + (guide?.openQuestions ?? [])).joined(separator: "\n"), 5),
                Field("Limitations", ((note.assessment?.limitations ?? []) + (wiki?.limitations ?? [])).joined(separator: "\n"), 5),
                Field("Source text", note.content, 2)
            ].filter { !$0.normalized.isEmpty }
        }
    }
    private let documents: [Document]
    init(_ notes: [Note] = []) {
        var result = [Document]()
        for note in notes {
            if Task.isCancelled { break }
            result.append(Document(note))
        }
        documents = result
    }

    func facets(archived: Bool) -> (kinds: [String], tags: [String:Int], counts: [String:Int]) {
        var counts = [String:Int](), tags = [String:Int]()
        for doc in documents where doc.note.project == nil && (doc.note.archived == true) == archived {
            counts[doc.note.category ?? "Unclassified", default: 0] += 1
            for tag in doc.tags { tags[tag, default: 0] += 1 }
        }
        return (counts.keys.sorted(), tags, counts)
    }

    func find(_ filters: Filters, includeAll: Bool = false) -> [Hit] {
        let query = Query(filters.query), required = filters.tags.union(query.tags)
        var matches = [(hit: Hit, score: Int)]()
        for doc in documents {
            if Task.isCancelled { return [] }
            let n = doc.note
            if !includeAll && (n.project != nil || (n.archived == true) != filters.archive) { continue }
            guard (!filters.pinned || n.isPinned == true), filters.kind.isEmpty || (n.category ?? "Unclassified") == filters.kind,
                  required.isSubset(of: doc.tags) else { continue }
            var score = 0, counts = [Int:Int]()
            for term in query.terms {
                guard let i = doc.fields.firstIndex(where: { $0.normalized.contains(term) }) else { break }
                score += doc.fields[i].weight
                counts[i, default: 0] += 1
            }
            guard counts.values.reduce(0,+) == query.terms.count else { continue }
            if query.terms.count > 1, doc.fields.first?.label == "Title", doc.fields[0].normalized.contains(query.terms.joined(separator: " ")) { score += 12 }
            var hit = Hit(note: n)
            let best = counts.keys.sorted { counts[$0] == counts[$1] ? $0 < $1 : counts[$0]! > counts[$1]! }
            if let i = best.first(where: { doc.fields[$0].label != "Title" }) {
                let field = doc.fields[i]
                hit.field = field.label
                hit.snippet = Self.excerpt(field.raw, terms: query.terms)
            }
            matches.append((hit, score))
        }
        return matches.sorted { left, right in
            if filters.order == .title {
                let comparison = left.hit.note.title.localizedStandardCompare(right.hit.note.title)
                if comparison != .orderedSame { return comparison == .orderedAscending }
            }
            if filters.order == .relevant, left.score != right.score { return left.score > right.score }
            if left.hit.note.dateCreated != right.hit.note.dateCreated { return left.hit.note.dateCreated > right.hit.note.dateCreated }
            return left.hit.id.uuidString < right.hit.id.uuidString
        }.map(\.hit)
    }

    private static func excerpt(_ raw: String, terms: [String]) -> String {
        let match = terms.lazy.compactMap { raw.range(of: $0, options: [.caseInsensitive,.diacriticInsensitive]) }.first
        let start = match.map { raw.index($0.lowerBound, offsetBy: -37, limitedBy: raw.startIndex) ?? raw.startIndex } ?? raw.startIndex
        let end = raw.index(start, offsetBy: 160, limitedBy: raw.endIndex) ?? raw.endIndex
        return (start == raw.startIndex ? "" : "…") + raw[start..<end].split(whereSeparator: \.isWhitespace).joined(separator: " ") + (end == raw.endIndex ? "" : "…")
    }
}
