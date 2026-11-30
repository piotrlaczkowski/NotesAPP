import Foundation

/// Enhanced search service with semantic capabilities
/// Currently uses improved keyword search; can be extended with embeddings later
actor SearchService {
    static let shared = SearchService()
    
    private init() {}
    
    /// Search notes with enhanced semantic matching
    /// Returns notes sorted by relevance score
    func search(notes: [Note], query: String) -> [SearchResult] {
        guard !query.isEmpty else { return [] }
        
        let normalizedQuery = normalize(query)
        let queryTerms = extractTerms(normalizedQuery)
        
        var results: [SearchResult] = []
        
        for note in notes {
            let score = calculateRelevanceScore(note: note, queryTerms: queryTerms, originalQuery: normalizedQuery)
            if score > 0 {
                results.append(SearchResult(note: note, relevanceScore: score))
            }
        }
        
        // Sort by relevance (highest first)
        return results.sorted { $0.relevanceScore > $1.relevanceScore }
    }
    
    /// Calculate relevance score for a note based on search query
    private func calculateRelevanceScore(note: Note, queryTerms: [String], originalQuery: String) -> Double {
        guard !queryTerms.isEmpty else { return 0 }
        let title = normalize(note.title)
        let topics = normalize((KnowledgeIndex.topics(note) + note.tags + [note.category ?? "", note.url?.host ?? ""]).joined(separator: " "))
        let evidence = normalize([note.summary, note.annotation ?? "", note.whatIsIt ?? "", note.whyAdvantageous ?? "",
                                  note.keyInsights.joined(separator: " "), note.wikiBrief?.summary ?? "", note.wikiBrief?.contribution ?? "",
                                  note.wikiBrief?.whyKeep ?? "", note.impactStatement, note.potentialApplications].joined(separator: " "))
        let excerpt = normalize(String(note.content.prefix(10000)))
        var matches = 0
        var score = 0.0
        for term in queryTerms {
            if title.contains(term) { score += 10 }
            else if topics.contains(term) { score += 7 }
            else if evidence.contains(term) { score += 4 }
            else if excerpt.contains(term) { score += 1 }
            else { continue }
            matches += 1
        }
        guard matches > 0 else { return 0 }
        if title.contains(originalQuery) { score += 8 }
        return score * Double(matches) / Double(queryTerms.count)
    }

    private func normalize(_ text: String) -> String { KnowledgeIndex.normalize(text) }

    private func extractTerms(_ query: String) -> [String] {
        let stop: Set<String> = ["the","and","for","with","that","this","from","have","what","which","where","when","why","how","are","did","does","can","about","into","was","any","some","summarize","compare","show","find","saved","notes","sources","papers","please","most","between","their","using","give","tell","could","would","has","use","were","our","its","your","there","them","these","those"]
        return Set(query.split(separator: " ").map(String.init).filter { $0.count > 1 && !stop.contains($0) && !["to","of","my","in","on","an","as","is","it","do","me","at","by","be","or"].contains($0) }).sorted()
    }

    func filterByCategory(_ notes: [Note], category: String?) -> [Note] {
        guard let category = category else { return notes }
        return notes.filter { $0.category == category }
    }
    
    /// Filter notes by tag
    func filterByTag(_ notes: [Note], tag: String) -> [Note] {
        return notes.filter { $0.tags.contains(tag) }
    }
    
    /// Filter notes by multiple tags (OR logic - note has any of these tags)
    func filterByTags(_ notes: [Note], tags: Set<String>) -> [Note] {
        guard !tags.isEmpty else { return notes }
        return notes.filter { !Set($0.tags).isDisjoint(with: tags) }
    }
}

/// Search result with relevance score
struct SearchResult {
    let note: Note
    let relevanceScore: Double
}

