import Foundation

/// Extracts sentences verbatim when an older capture has no structured brief.
struct SourceExtract {
    let sentences: [String]

    init(text: String) {
        var excerpt = String(text.prefix(18_000))
        if let abstract = excerpt.range(of: #"\babstract\s*[:\n]"#, options: [.regularExpression, .caseInsensitive]) {
            excerpt = String(excerpt[abstract.upperBound...])
        }
        if let end = excerpt.range(of: #"\b(?:submission history|arXiv-issued DOI|references & citations|full-text links|view this version)\b"#, options: [.regularExpression, .caseInsensitive]) {
            excerpt = String(excerpt[..<end.lowerBound])
        }
        let text = String(excerpt.prefix(8_000)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var found = [String]()
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { part, _, _, stop in
            guard let part else { return }
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            let navigation = ["search arxiv", "view a pdf", "skip to content", "open navigation", "doi.org", "arxiv:"].contains(where: lower.contains)
            if (24...900).contains(trimmed.count), !navigation { found.append(trimmed) }
            stop = found.count >= 32
        }
        sentences = found
    }

    func matching(_ markers: [String], excluding: Set<String> = [], count: Int = 1) -> [String] {
        Array(sentences.filter { text in
            !excluding.contains(text) && markers.contains(where: text.lowercased().contains)
        }.prefix(count))
    }
    var problem: String? { matching(["we test whether", "we investigate", "we ask", "we study", "remains unclear", "the challenge", "a challenge", "the problem", "is difficult", "aims to"]).first }
    var method: String? { matching(["we compare", "we evaluate", "we propose", "we present", "we introduce", "we design", "we develop", "our approach", "our method", "we conduct", "we train"]).first }
    var results: [String] { matching(["we find", "we show", "results show", "we observe", "we demonstrate", "outperform", "wins on", "we achieve", "draw the conclusion", "improves by", "reduces the", "increases the"], count: 3) }
    var limitations: [String] { matching(["depends on", "only when", "is limited", "a limitation", "does not generalize", "fails to generalize", "did not improve", "does not improve", "lose this advantage"], count: 2) }
    var recommendation: String? { matching(["we recommend", "if you need", "practitioners can", "future work should", "we suggest testing"]).first }

    func concepts(title: String, startingWith tags: [String]) -> [String] {
        func signature(_ term: String) -> String {
            KnowledgeIndex.normalize(term).split(separator: " ").map {
                if ["tune", "tunes", "tuned", "tuning"].contains($0) { return "tune" }
                return $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : String($0)
            }.joined(separator: " ")
        }
        var seen = Set<String>()
        var result = tags.filter { seen.insert(signature($0)).inserted }
        var frequency = [String: Int]()
        let nounHeads: Set<String> = ["model", "models", "learning", "network", "networks", "training", "system", "systems", "data"]
        let modifiers: Set<String> = ["fine", "better", "new", "small", "large", "higher", "lower", "different", "same", "many", "more", "fewer", "prior", "first", "second"]
        let excerpts = [title] + Array(sentences.prefix(18))
        for excerpt in excerpts {
            let text = excerpt.lowercased().replacingOccurrences(of: "‑", with: "-").replacingOccurrences(of: "–", with: "-")
            let tokens = text.split { !$0.isLetter && !$0.isNumber && $0 != "-" }
                .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "-")) }
            for (a, b) in zip(tokens, tokens.dropFirst()) {
                guard ResearchGraph.informativeWord(a), (ResearchGraph.informativeWord(b) || nounHeads.contains(b)),
                      !modifiers.contains(a), !modifiers.contains(b), a != b else { continue }
                frequency[a + " " + b, default: 0] += 1
            }
        }
        let ranked = frequency.keys.filter { frequency[$0]! > 1 }.sorted {
            frequency[$0] == frequency[$1] ? $0 < $1 : frequency[$0]! > frequency[$1]!
        }
        let pattern = #"\b[A-Z][A-Z0-9]{2,}(?: [A-Z]{2,})?\b"#
        let sample = excerpts.joined(separator: " ")
        let names = (try? NSRegularExpression(pattern: pattern))?.matches(in: sample, range: NSRange(sample.startIndex..., in: sample))
            .compactMap { Range($0.range, in: sample).map { String(sample[$0]) } }
            .filter { !["PDF", "DOI", "URL", "HTML", "HTTP", "HTTPS", "ABSTRACT"].contains($0) } ?? []
        var uniqueNames = Set<String>()
        let benchmarks = names.filter { uniqueNames.insert($0).inserted }.prefix(2)
        for phrase in Array(ranked.prefix(1)) + benchmarks + ranked where seen.insert(signature(phrase)).inserted {
            result.append(phrase)
            if result.count >= 5 { break }
        }
        return Array(result.prefix(5))
    }
}
