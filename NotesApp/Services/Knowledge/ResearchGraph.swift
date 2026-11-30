import Foundation

/// A thematic relationship requires an identifiable shared topic or multiple distinguishing words.
/// Only a saved citation to the other source's URL establishes a citation edge.
struct ResearchGraph {
    struct Node {
        let note: Note
        let topics: Set<String>
        let titleWords: Set<String>
        let words: Set<String>
        let searchText: String
        var community = -1
    }

    struct Edge: Identifiable {
        let id: Int
        let a: Int
        let b: Int
        let topics: [String]
        let words: [String]
        let aCitesB: Bool
        let bCitesA: Bool
        let aLinksB: Bool
        let bLinksA: Bool
        let weight: Double
        var isCitation: Bool { aCitesB || bCitesA }
        var hasSourceLink: Bool { aLinksB || bLinksA }
        func other(_ node: Int) -> Int { a == node ? b : a }
        func explanation(from node: Int) -> String {
            var reasons = [String]()
            if aCitesB && bCitesA { reasons.append("Cite each other") }
            else if isCitation { reasons.append((node == a ? aCitesB : bCitesA) ? "Selected source cites this" : "Cites the selected source") }
            if !isCitation && hasSourceLink {
                let outward = node == a ? aLinksB : bLinksA
                reasons.append(outward ? "Its link or identifier appears in the selected source" : "Contains the selected source’s link or identifier")
            }
            if !topics.isEmpty { reasons.append("Shared topics · " + topics.joined(separator: ", ")) }
            if !words.isEmpty { reasons.append("In both sources · " + words.prefix(4).joined(separator: ", ")) }
            return reasons.joined(separator: "\n")
        }
    }

    struct Community: Identifiable {
        let id: Int
        let label: String
        let members: [Int]
    }

    enum Relation: String, CaseIterable, Hashable {
        case all = "All connections", topics = "Shared topics", terms = "Similar wording", citations = "Citations", links = "Source links"
        func includes(_ edge: Edge) -> Bool {
            switch self {
            case .all: return true
            case .topics: return !edge.topics.isEmpty
            case .terms: return !edge.words.isEmpty
            case .citations: return edge.isCitation
            case .links: return edge.hasSourceLink
            }
        }
    }

    struct Filter: Hashable {
        var query = ""
        var kind = ""
        var topic = ""
        var community: Int?
        var relation = Relation.all
        var pinned = false
        var hasFilters: Bool { !query.isEmpty || !kind.isEmpty || !topic.isEmpty || community != nil || relation != .all || pinned }
    }

    struct Slice {
        let nodes: [Int]
        let edges: [Edge]
    }

    var nodes = [Node]()
    var edges = [Edge]()
    var incident = [[Int]]()
    var communities = [Community]()
    var topics = [String]()
    var kinds = [String]()

    func slice(_ filter: Filter, neighborsOf focus: Int? = nil) -> Slice {
        let terms = KnowledgeIndex.normalize(filter.query).split(separator: " ").map(String.init)
        var visible = Set(nodes.indices.filter { i in
            let n = nodes[i]
            return (filter.kind.isEmpty || (n.note.category ?? "Unclassified") == filter.kind)
                && (filter.topic.isEmpty || n.topics.contains(filter.topic))
                && (filter.community == nil || n.community == filter.community)
                && (!filter.pinned || n.note.isPinned == true)
                && terms.allSatisfy(n.searchText.contains)
        })
        if let focus, visible.contains(focus) {
            let peers = incident[focus].map { edges[$0] }.filter(filter.relation.includes).map { $0.other(focus) }
            visible.formIntersection([focus] + peers)
        }
        let connections = edges.filter { visible.contains($0.a) && visible.contains($0.b) && filter.relation.includes($0) }
        return Slice(nodes: visible.sorted(), edges: connections)
    }

    private static let stop: Set<String> = Set("""
    the and for from are was were has had can cannot may might our ours you your yours its his her their them
    all any one two not nor too via per yet but off onto than then out how why who whose whom when where
    few both each such new via into once only even said says throughout including being would should could
    about above across after again against along almost already also among another around available based
    basic been before being below between both build building built called code comes common compared
    comprehensive content could current data develop developed each efficient enables even every example
    existing explore features first form framework frameworks from general github given have helps here
    high however implemented important including information into introducing introduces introduction
    large latest learning like main many method methods model models more most much need note novel
    offers often open other over overview page paper papers part platform popular possible powerful
    practical presents project projects provide provided provides public rather read readme real recent
    related repo report repositories repository research researchers result results review same series
    several should simple since small software some source study such support supports system systems
    than that their them there these they this those through tool tools toward under unlike used useful
    uses using various version well what when where which while will with within without work working would
    """.split(whereSeparator: \.isWhitespace).map(String.init))
    private static let generic: Set<String> = ["ai", "ai ml", "development", "information", "article", "code", "code repository", "documentation", "general", "github", "news", "paper", "personal note", "research", "research brief", "research paper", "unclassified", "xxx"]

    static func informativeWord(_ word: String) -> Bool {
        word.count >= 3 && word.contains(where: \.isLetter) && !stop.contains(word)
    }

    private static func words(_ text: String) -> [String] {
        KnowledgeIndex.normalize(text).split(separator: " ").map(String.init).filter {
            informativeWord($0)
        }
    }

    private static let linksInText = try! NSRegularExpression(pattern: #"https?://[^\s<>"\]]+|\barxiv:\s*\d{4}\.\d{4,5}(?:v\d+)?|\b10\.\d{4,9}/[-._;()/:a-z0-9]+"#, options: .caseInsensitive)

    private static func referenceKey(_ url: URL) -> String {
        let host = url.host?.lowercased() ?? ""
        if host == "arxiv.org" || host == "www.arxiv.org", url.path.hasPrefix("/abs/") || url.path.hasPrefix("/pdf/") {
            let id = String(url.path.dropFirst(5)).replacingOccurrences(of: #"\.pdf$|v\d+$"#, with: "", options: .regularExpression)
            return "arxiv:" + id.lowercased()
        }
        if host == "doi.org" || host == "dx.doi.org" { return "doi:" + url.path.dropFirst().lowercased() }
        return CaptureItem.identity(for: url)
    }

    private static func links(in text: String, matching byURL: [String: [Int]]) -> Set<Int> {
        var ids = Set<Int>()
        let range = NSRange(text.startIndex..., in: text)
        linksInText.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match, let range = Range(match.range, in: text) else { return }
            var value = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;!?'"))
            if value.hasSuffix(")"), value.filter({ $0 == "(" }).count < value.filter({ $0 == ")" }).count { value.removeLast() }
            let key: String
            if value.lowercased().hasPrefix("arxiv:") {
                key = value.lowercased().filter { !$0.isWhitespace }.replacingOccurrences(of: #"v\d+$"#, with: "", options: .regularExpression)
            } else if value.hasPrefix("10.") {
                key = "doi:" + value.lowercased()
            } else if let url = URL(string: value) { key = referenceKey(url) }
            else { return }
            ids.formUnion(byURL[key] ?? [])
        }
        return ids
    }

    static func build(_ notes: [Note]) -> Self {
        var graph = Self()
        let sources = notes.filter { $0.archived != true && $0.project == nil }.sorted { $0.id.uuidString < $1.id.uuidString }
        graph.nodes = sources.map { note in
            let allTopics = Set(KnowledgeIndex.topics(note) + note.tags.map(KnowledgeIndex.normalize))
            let topics = allTopics.subtracting(generic).union((note.manualTags ?? []).map(KnowledgeIndex.normalize)).subtracting([""])
            let brief = note.displayedWikiBrief?.summary.nonEmpty ?? note.summary
            let title = Set(words(note.title))
            let terms = title.union(words(String(brief.prefix(440))).prefix(45))
            let search = KnowledgeIndex.normalize([note.title, topics.sorted().joined(separator: " "), brief, note.category ?? ""].joined(separator: " "))
            return Node(note: note, topics: topics, titleWords: title, words: terms, searchText: search)
        }
        let count = sources.count
        graph.incident = Array(repeating: [], count: count)
        var byTopic = [String: [Int]](), byWord = [String: [Int]](), byURL = [String: [Int]]()
        for (i, n) in graph.nodes.enumerated() {
            for topic in n.topics { byTopic[topic, default: []].append(i) }
            for word in n.words { byWord[word, default: []].append(i) }
            for url in [n.note.url, n.note.repositoryURL].compactMap({ $0 }) {
                byURL[referenceKey(url), default: []].append(i)
            }
        }
        graph.topics = byTopic.keys.sorted()
        graph.kinds = Set(sources.map { $0.category ?? "Unclassified" }).sorted()
        let byID = Dictionary(uniqueKeysWithValues: sources.enumerated().map { ($0.element.id, $0.offset) })
        let cited = sources.map { note in
            var targets = Set<Int>()
            for ref in note.citations ?? [] {
                if let id = ref.sourceID, let index = byID[id] { targets.insert(index) }
                targets.formUnion(byURL[referenceKey(ref.url)] ?? [])
            }
            return targets
        }
        let linked = sources.map { links(in: $0.content, matching: byURL) }
        var referencedBy = Array(repeating: [Int](), count: count)
        for i in sources.indices {
            for target in cited[i].union(linked[i]) { referencedBy[target].append(i) }
        }
        let commonLimit = max(3, Int(Double(count) * 0.48))
        let distinctive = byWord.filter { $0.value.count > 1 && $0.value.count <= commonLimit }
        func rarity(_ frequency: Int) -> Double { 1 + log((Double(count) + 1) / (Double(frequency) + 1)) }
        for (i, a) in graph.nodes.enumerated() {
            if Task.isCancelled { return Self() }
            var candidates = cited[i].union(linked[i]).union(referencedBy[i])
            for t in a.topics { candidates.formUnion(byTopic[t] ?? []) }
            for w in a.words { candidates.formUnion(distinctive[w] ?? []) }
            for j in candidates.sorted() where j > i {
                let b = graph.nodes[j]
                let tags = a.topics.intersection(b.topics).sorted()
                let shared = a.words.intersection(b.words).filter { distinctive[$0] != nil }.sorted {
                    let lhs = byWord[$0]!.count, rhs = byWord[$1]!.count
                    return lhs == rhs ? $0 < $1 : lhs < rhs
                }
                let lexical = shared.count >= 2 && shared.contains { a.titleWords.contains($0) || b.titleWords.contains($0) } ? shared : []
                let forward = cited[i].contains(j), reverse = cited[j].contains(i)
                let linksOut = linked[i].contains(j), linksIn = linked[j].contains(i)
                guard forward || reverse || linksOut || linksIn || !tags.isEmpty || !lexical.isEmpty else { continue }
                let topical = tags.reduce(0.0) { $0 + 2.4 * rarity(byTopic[$1]!.count) }
                let wording = lexical.prefix(6).reduce(0.0) { $0 + 0.6 * rarity(byWord[$1]!.count) }
                let edge = Edge(id: graph.edges.count, a: i, b: j, topics: tags, words: lexical,
                                aCitesB: forward, bCitesA: reverse, aLinksB: linksOut, bLinksA: linksIn,
                                weight: topical + wording + (forward || reverse ? 12 : linksOut || linksIn ? 8 : 0))
                graph.incident[i].append(edge.id)
                graph.incident[j].append(edge.id)
                graph.edges.append(edge)
            }
        }
        graph.assignCommunities(topicFrequency: byTopic.mapValues(\.count), wordFrequency: byWord.mapValues(\.count))
        return graph
    }

    /// Greedy local moves maximize weighted modularity. Stable traversal resolves equal scores consistently.
    private mutating func assignCommunities(topicFrequency: [String: Int], wordFrequency: [String: Int]) {
        guard !edges.isEmpty else { return }
        let degree = incident.map { $0.reduce(0.0) { $0 + edges[$1].weight } }
        let total = degree.reduce(0, +)
        var volumes = degree
        var labels = Array(nodes.indices)
        let order = nodes.indices.sorted { degree[$0] == degree[$1] ? $0 < $1 : degree[$0] > degree[$1] }
        for _ in 0..<24 {
            var moved = false
            for i in order where degree[i] > 0 {
                let old = labels[i]
                volumes[old] -= degree[i]
                var neighbors = [Int: Double]()
                for index in incident[i] {
                    let e = edges[index]
                    neighbors[labels[e.other(i)], default: 0] += e.weight
                }
                func gain(_ label: Int) -> Double { (neighbors[label] ?? 0) - degree[i] * volumes[label] / total }
                var best = old, bestGain = gain(old)
                for label in neighbors.keys.sorted() {
                    let score = gain(label)
                    if score > bestGain + 0.000001 { best = label; bestGain = score }
                }
                labels[i] = best
                volumes[best] += degree[i]
                if best != old { moved = true }
            }
            if !moved { break }
        }
        let groups = Dictionary(grouping: nodes.indices.filter { !incident[$0].isEmpty }, by: { labels[$0] })
            .values.filter { $0.count > 1 }.sorted { $0.count == $1.count ? $0[0] < $1[0] : $0.count > $1.count }
        var used = Set<String>()
        for (id, members) in groups.enumerated() {
            var scores = [String: Double]()
            for i in members {
                for t in nodes[i].topics { scores[t, default: 0] += 3 / sqrt(Double(topicFrequency[t] ?? 1)) }
                for w in nodes[i].titleWords { scores[w, default: 0] += 0.65 / sqrt(Double(wordFrequency[w] ?? 1)) }
            }
            let ranked = scores.keys.sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0]! > scores[$1]! }
            let name = ranked.first { !used.contains($0) } ?? ranked.first ?? nodes[members[0]].note.title
            used.insert(name)
            communities.append(Community(id: id, label: name, members: members))
            for i in members { nodes[i].community = id }
        }
    }
}
