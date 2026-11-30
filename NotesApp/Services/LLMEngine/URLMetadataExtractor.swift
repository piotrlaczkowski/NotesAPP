import Foundation

// MARK: - URL Metadata Extraction Test Implementation

/// Standalone URL metadata extraction for testing and iteration
/// This will be integrated into the production code after testing

struct URLMetadata: Codable {
    let title: String?
    let summary: String?
    let tags: [String]
    let category: String?
    let whatIsIt: String?
    let whyAdvantageous: String?
    
    // Legacy support for description field if needed, but we prefer specific fields
    var description: String? { summary }
    
    init(title: String? = nil, summary: String? = nil, tags: [String] = [], category: String? = nil, whatIsIt: String? = nil, whyAdvantageous: String? = nil) {
        self.title = title
        self.summary = summary
        self.tags = tags
        self.category = category
        self.whatIsIt = whatIsIt
        self.whyAdvantageous = whyAdvantageous
    }
}

struct URLMetadataExtractor {
    
    // MARK: - Prompt Builder
    
    static func buildExtractionPrompt(url: URL, content: String, metadata: ContentMetadata?) -> String {
        // Detect content type
        let isArxiv = url.absoluteString.contains("arxiv.org")
        let _ = url.absoluteString.contains("github.com") // Suppress warning
        let isPaper = isArxiv || url.absoluteString.contains("paper") || content.lowercased().contains("abstract")
        
        // Provide substantial content for analysis
        let maxContentLength = isPaper ? 8000 : 5000
        let contentToInclude: String
        if content.count > maxContentLength {
            if isPaper {
                let beginning = String(content.prefix(maxContentLength * 3 / 4))
                let end = String(content.suffix(maxContentLength / 4))
                contentToInclude = "\(beginning)\n\n[... middle sections truncated ...]\n\n\(end)"
            } else {
                let beginning = String(content.prefix(maxContentLength * 2 / 3))
                let end = String(content.suffix(maxContentLength / 3))
                contentToInclude = "\(beginning)\n\n[... content truncated ...]\n\n\(end)"
            }
        } else {
            contentToInclude = content
        }
        
        // Build prompt - SIMPLER for small models
        var prompt = """
        Extract metadata from this content and return ONLY valid JSON with these exact fields:

        {
          "title": "the exact title",
          "summary": "2-3 sentences about what this is",
          "whatIsIt": "One sentence starting with: A research paper about... or A tool for... or An article about...",
          "whyAdvantageous": "Why someone would use this",
          "category": "Research Paper",
          "tags": ["tag1", "tag2", "tag3"]
        }

        IMPORTANT: Use these exact field names: title, summary, whatIsIt, whyAdvantageous, category, tags
        Do NOT use: description, or any other field names.

        Content to analyze:
        \(contentToInclude)
        
        URL: \(url.absoluteString)
        
        """

        // Add metadata if available
        if let metadata = metadata {
            let metadataContext = metadata.contextString()
            if !metadataContext.isEmpty {
                prompt += "\nMETADATA: \(metadataContext)\n\n"
            }
        }

        // Simple instructions
        prompt += """

        Instructions:
        - Extract the exact title
        - Write summary in your own words (do not copy abstract)
        - For category, choose ONE: Research Paper, Code Repository, Article, Tool, Documentation, Tutorial, Other
        - Provide 5-8 relevant tags

        Return ONLY the JSON object above with filled values. No other text.
        """
        
        return prompt
    }
    
    // MARK: - JSON Parser
    
    static func parseJSONResponse(_ response: String) -> URLMetadata? {
        var jsonString = response.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if jsonString.hasPrefix("```json") {
            jsonString = String(jsonString.dropFirst(7))
        } else if jsonString.hasPrefix("```") {
            jsonString = String(jsonString.dropFirst(3))
        }
        
        if jsonString.hasSuffix("```") {
            jsonString = String(jsonString.dropLast(3))
        }
        
        jsonString = jsonString.trimmingCharacters(in: .whitespacesAndNewlines)
        
        if let jsonStart = jsonString.range(of: "{"),
           let jsonEnd = jsonString.range(of: "}", options: .backwards) {
            let jsonRange = jsonStart.lowerBound..<jsonEnd.upperBound
            jsonString = String(jsonString[jsonRange])
        }
        
        guard let data = jsonString.data(using: .utf8) else {
            return nil
        }
        
        do {
            let decoder = JSONDecoder()
            return try decoder.decode(URLMetadata.self, from: data)
        } catch {
            // Try manual parsing if Codable fails
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let title = json["title"] as? String

                // Handle both correct and incorrect field names
                var summary = json["summary"] as? String
                var whatIsIt = json["whatIsIt"] as? String
                let whyAdvantageous = json["whyAdvantageous"] as? String

                // Fallback: if model used 'description' instead of structured fields
                if let description = json["description"] as? String {
                    // Use description as summary if summary is missing
                    if summary == nil || summary!.isEmpty {
                        summary = description
                    }
                    // Use description as whatIsIt if missing
                    if whatIsIt == nil || whatIsIt!.isEmpty {
                        whatIsIt = description
                    }
                }

                let tags = json["tags"] as? [String] ?? []
                let category = json["category"] as? String
                
                return URLMetadata(
                    title: title,
                    summary: summary,
                    tags: tags,
                    category: category,
                    whatIsIt: whatIsIt,
                    whyAdvantageous: whyAdvantageous
                )
            }
            return nil
        }
    }
    
    // Clean description field to remove prompt text
    private static func cleanDescription(_ description: String) -> String? {
        var cleaned = description.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // First, try to find where actual content starts (after prompt text)
        // Look for common separators that indicate content start
        let contentSeparators = [
            "Why it is useful:",
            "Why it's useful:",
            "This",
            "The",
            "It",
            "A ",
            "An "
        ]
        
        // Find the earliest content separator
        var earliestContentIndex: String.Index? = nil
        for separator in contentSeparators {
            if let range = cleaned.range(of: separator, options: .caseInsensitive) {
                if earliestContentIndex == nil || range.lowerBound < earliestContentIndex! {
                    earliestContentIndex = range.lowerBound
                }
            }
        }
        
        // If we found a content start point, use everything from there
        if let contentStart = earliestContentIndex {
            let beforeContent = String(cleaned[..<contentStart]).lowercased()
            // Only skip if what comes before is clearly prompt text
            if beforeContent.contains("you are an expert") || 
               beforeContent.contains("extract comprehensive") ||
               beforeContent.contains("critical:") ||
               beforeContent.contains("required:") {
                cleaned = String(cleaned[contentStart...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        
        // Remove common prompt phrases (but be more careful - only remove if they're at the start)
        let promptPhrases = [
            "You are an expert technical analyst specializing in extracting deep insights about projects, research papers, and code repositories.",
            "You are an expert technical analyst specializing in extracting deep insights",
            "You are an expert technical analyst",
            "Extract comprehensive metadata from this URL",
            "Extract comprehensive metadata",
            "Why it is useful: Why it is useful:",
            "Why it is useful:",
            "* What the resource is and what it does",
            "What the resource is and what it does",
            "* The core technology, approach, or methodology",
            "The core technology, approach, or methodology",
            "* Key features and capabilities",
            "Key features and capabilities",
            "* What problem it solves or what gap it fills",
            "What problem it solves or what gap it fills",
            "- A value proposition section starting with",
            "A value proposition section starting with",
            "that details:",
            "A detailed overview",
            "A value proposition section",
            "CRITICAL: Extract ACTUAL",
            "FORBIDDEN generic phrases",
            "REQUIRED: Extract",
            "Example format:",
            "If you cannot find",
            "NEVER use vague statements",
            "about projects, research papers, and code repositories",
            "specializing in extracting deep insights about projects"
        ]
        
        // Remove prompt phrases, but only if they appear at the start or as whole phrases
        for phrase in promptPhrases {
            let lowerCleaned = cleaned.lowercased()
            let lowerPhrase = phrase.lowercased()
            
            // Remove if at start
            if lowerCleaned.hasPrefix(lowerPhrase) {
                cleaned = String(cleaned.dropFirst(phrase.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            // Remove if appears as a whole phrase (with word boundaries)
            else if let range = cleaned.range(of: phrase, options: .caseInsensitive) {
                let before = String(cleaned[..<range.lowerBound])
                let after = String(cleaned[range.upperBound...])
                // Check if it's a whole phrase (surrounded by spaces/punctuation)
                let charBefore = before.isEmpty ? " " : before.last!
                let charAfter = after.isEmpty ? " " : after.first!
                if charBefore.isWhitespace || charBefore.isPunctuation,
                   charAfter.isWhitespace || charAfter.isPunctuation {
                    cleaned = (before + after).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        
        // Remove instruction patterns at the start
        cleaned = cleaned.replacingOccurrences(of: #"^\s*[-*•]\s*"#, with: "", options: [.regularExpression, .anchored])
        cleaned = cleaned.replacingOccurrences(of: #"^\d+\.\s*"#, with: "", options: [.regularExpression, .anchored])
        
        // Remove example text in brackets
        cleaned = cleaned.replacingOccurrences(of: #"\[Specific metrics[^\]]*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        cleaned = cleaned.replacingOccurrences(of: #"\[NOT generic statements[^\]]*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        cleaned = cleaned.replacingOccurrences(of: #"\[ACTUAL[^\]]*\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        cleaned = cleaned.replacingOccurrences(of: #"\[.*?97%.*?storage.*?\]"#, with: "", options: [.regularExpression, .caseInsensitive])
        
        // Clean up multiple spaces and newlines
        cleaned = cleaned.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: #"\n\s*\n"#, with: " ", options: .regularExpression)
        
        // Remove leading/trailing whitespace
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        
        // If we have substantial content (even if it contains some prompt text), try to extract the useful parts
        if cleaned.count > 50 {
            // Try to extract content after "Why it is useful:" if present
            if let usefulRange = cleaned.range(of: "Why it is useful:", options: .caseInsensitive) {
                let usefulPart = String(cleaned[usefulRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if usefulPart.count > 30 {
                    // Clean the useful part
                    var cleanedUseful = usefulPart
                    // Remove example brackets
                    cleanedUseful = cleanedUseful.replacingOccurrences(of: #"\[.*?\]"#, with: "", options: [.regularExpression, .caseInsensitive])
                    cleanedUseful = cleanedUseful.trimmingCharacters(in: .whitespacesAndNewlines)
                    if cleanedUseful.count > 20 {
                        return cleanedUseful
                    }
                }
            }
            
            // If we have substantial content, return it even if it might have some prompt remnants
            // Better to have something than nothing
            return cleaned
        }
        
        // For shorter content, be more strict
        if cleaned.count < 20 || isPromptText(cleaned) {
            return nil
        }
        
        return cleaned.isEmpty ? nil : cleaned
    }
    
    // Helper to detect if text looks like prompt instructions
    private static func isPromptText(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        let promptKeywords = [
            "do not include",
            "do not repeat",
            "do not use",
            "forbidden",
            "required:",
            "critical:",
            "example format",
            "if you cannot find",
            "never use",
            "output exactly",
            "return only",
            "remember:",
            "the description field must",
            "you are an expert technical analyst"
        ]
        
        // If text contains multiple prompt keywords AND is short, it's likely prompt text
        let keywordCount = promptKeywords.filter { lowercased.contains($0) }.count
        // Be more lenient - only reject if it's clearly just instructions
        return keywordCount >= 3 || (keywordCount >= 2 && text.count < 50)
    }
    
    // Helper to find where actual content starts (after prompt text)
    private static func findContentStart(in text: String) -> String.Index? {
        // Look for common content start patterns (generic sentence starters)
        let contentStarters = [
            "This",
            "The",
            "A ",
            "An ",
            "It "
        ]
        
        for starter in contentStarters {
            if let range = text.range(of: starter, options: .caseInsensitive) {
                // Check if this looks like actual content (not in a bullet point or instruction)
                let beforeStart = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                if beforeStart.isEmpty || beforeStart.hasSuffix(":") || beforeStart.hasSuffix("-") {
                    return range.lowerBound
                }
            }
        }
        
        // Fallback: look for the first capitalized word that starts a sentence
        let sentencePattern = "(?:^|\\. )([A-Z][a-z]+\\s)"
        if let range = text.range(of: sentencePattern, options: .regularExpression) {
            return range.lowerBound
        }

        return nil
    }
    
    // Helper to find matching closing brace
    private static func findMatchingBrace(in string: String, startIndex: String.Index) -> String.Index? {
        var depth = 0
        var index = startIndex
        
        while index < string.endIndex {
            let char = string[index]
            if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0 {
                    return string.index(after: index)
                }
            }
            index = string.index(after: index)
        }
        
        return nil
    }
    
    // MARK: - Text Fallback Parser
    
    static func parseTextResponse(_ response: String) -> URLMetadata {
        var title: String? = nil
        var summary: String? = nil
        var tags: [String] = []
        var category: String? = nil
        var whatIsIt: String? = nil
        var whyAdvantageous: String? = nil
        
        let lines = response.components(separatedBy: .newlines)
        
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if trimmed.isEmpty {
                continue
            }
            
            let lower = trimmed.lowercased()
            
            if title == nil && (lower.hasPrefix("title:") || lower.hasPrefix("1. title:")) {
                title = getValue(from: trimmed, prefix: "title:")
            }
            
            if summary == nil && (lower.hasPrefix("summary:") || lower.hasPrefix("2. summary:")) {
                summary = getValue(from: trimmed, prefix: "summary:")
            }
            
            if whatIsIt == nil && (lower.hasPrefix("what is it:") || lower.hasPrefix("3. what is it:")) {
                whatIsIt = getValue(from: trimmed, prefix: "what is it:")
            }
            
            if whyAdvantageous == nil && (lower.hasPrefix("why it is useful:") || lower.hasPrefix("4. why it is useful:")) {
                whyAdvantageous = getValue(from: trimmed, prefix: "why it is useful:")
            }
            
            if category == nil && (lower.hasPrefix("category:") || lower.hasPrefix("5. category:")) {
                category = getValue(from: trimmed, prefix: "category:")
            }
            
            if lower.hasPrefix("tags:") || lower.hasPrefix("6. tags:") {
                let tagsString = getValue(from: trimmed, prefix: "tags:") ?? ""
                tags = tagsString.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
            }
        }
        
        return URLMetadata(
            title: title,
            summary: summary,
            tags: tags,
            category: category,
            whatIsIt: whatIsIt,
            whyAdvantageous: whyAdvantageous
        )
    }
    
    private static func getValue(from line: String, prefix: String) -> String? {
        if let range = line.range(of: prefix, options: .caseInsensitive) {
            return String(line[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
    
    // MARK: - Main Extraction Method
    
    /// Extract metadata from a URL using LLM
    /// This is the method to test and iterate on
    static func extractMetadata(
        from url: URL,
        content: String,
        metadata: ContentMetadata?,
        llmService: LLMService
    ) async throws -> URLMetadata {
        let separator = String(repeating: "=", count: 80)
        let dashSeparator = String(repeating: "-", count: 80)

        print("\n\(separator)")
        print("🔍 URL METADATA EXTRACTION DEBUG")
        print(separator)
        print("URL: \(url.absoluteString)")
        print("Content length: \(content.count) characters")
        print("Has metadata: \(metadata != nil)")
        print(dashSeparator)

        // Build prompt
        let prompt = buildExtractionPrompt(url: url, content: content, metadata: metadata)
        
        print("📝 PROMPT BUILT:")
        print("Prompt length: \(prompt.count) characters")
        print("First 500 chars of prompt:")
        print(String(prompt.prefix(500)))
        print(dashSeparator)

        // Call LLM
        print("🤖 CALLING LLM SERVICE...")
        print("LLM Service type: \(type(of: llmService))")

        let response: String
        do {
            response = try await llmService.generateChatResponse(prompt: prompt, context: nil)
            print("✅ LLM RESPONSE RECEIVED")
            print("Response length: \(response.count) characters")
            print("\n📄 FULL LLM RESPONSE:")
            print(response)
            print(dashSeparator)
        } catch {
            print("❌ LLM CALL FAILED: \(error)")
            print(separator)
            throw error
        }
        
        // Try JSON parsing first
        print("🔧 ATTEMPTING JSON PARSING...")
        if let jsonMetadata = parseJSONResponse(response) {
            print("✅ JSON PARSING SUCCESSFUL")
            print("Extracted metadata:")
            print("  Title: \(jsonMetadata.title ?? "nil")")
            print("  Summary: \(jsonMetadata.summary ?? "nil")")
            print("  What Is It: \(jsonMetadata.whatIsIt ?? "nil")")
            print("  Why Advantageous: \(jsonMetadata.whyAdvantageous ?? "nil")")
            print("  Category: \(jsonMetadata.category ?? "nil")")
            print("  Tags: \(jsonMetadata.tags.joined(separator: ", "))")
            print(separator)
            return jsonMetadata
        }
        
        // Fallback to text parsing
        print("⚠️ JSON PARSING FAILED - USING TEXT FALLBACK")
        let textMetadata = parseTextResponse(response)
        print("Extracted metadata (text parsing):")
        print("  Title: \(textMetadata.title ?? "nil")")
        print("  Summary: \(textMetadata.summary ?? "nil")")
        print("  What Is It: \(textMetadata.whatIsIt ?? "nil")")
        print("  Why Advantageous: \(textMetadata.whyAdvantageous ?? "nil")")
        print("  Category: \(textMetadata.category ?? "nil")")
        print("  Tags: \(textMetadata.tags.joined(separator: ", "))")
        print(separator)

        return textMetadata
    }
}





