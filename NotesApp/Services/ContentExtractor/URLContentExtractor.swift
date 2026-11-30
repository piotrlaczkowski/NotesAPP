import Foundation

actor URLContentExtractor {
    static let shared = URLContentExtractor()
    
    struct ExtractionResult {
        let content: String
        let metadata: ContentMetadata
        var fullTextPDF = false
    }
    
    func extractContent(from url: URL) async throws -> String {
        // Check if URL points to a PDF
        if url.pathExtension.lowercased() == "pdf" || url.absoluteString.lowercased().contains(".pdf") {
            if let pdfText = try? await PDFExtractor.extractText(from: url), !pdfText.isEmpty {
                return pdfText
            }
            // Fall through to web content if PDF extraction fails
        }
        
        // Route to specialized extractors based on domain
        if url.host?.contains("arxiv.org") == true {
            return try await extractArXivContent(url: url)
        } else if KnowledgeIndex.category(url) == "Code Repository" {
            return try await extractGitHubContent(url: url)
        } else if url.host?.contains("medium.com") == true {
            return try await extractMediumContent(url: url)
        } else if url.host?.contains("twitter.com") == true || url.host?.contains("x.com") == true {
            return try await extractTwitterContent(url: url)
        } else if url.host?.contains("youtube.com") == true || url.host?.contains("youtu.be") == true {
            return try await extractYouTubeContent(url: url)
        } else if url.host?.contains("linkedin.com") == true {
            return try await extractLinkedInContent(url: url)
        } else if url.host?.contains("stackoverflow.com") == true || url.host?.contains("stackexchange.com") == true {
            return try await extractStackOverflowContent(url: url)
        } else if url.host?.contains("producthunt.com") == true {
            return try await extractProductHuntContent(url: url)
        } else if url.host?.contains("reddit.com") == true {
            return try await extractRedditContent(url: url)
        } else if url.host?.contains("wikipedia.org") == true {
            return try await extractWikipediaContent(url: url)
        } else if url.host?.contains("substack.com") == true {
            return try await extractSubstackContent(url: url)
        } else if url.host?.contains("notion.so") == true {
            return try await extractNotionContent(url: url)
        } else if url.host?.contains("docs.google.com") == true {
            return try await extractGoogleDocsContent(url: url)
        } else {
            return try await extractWebContent(url: url)
        }
    }
    
    /// Enhanced extraction that returns both content and metadata
    /// This method is more efficient as it extracts both from a single fetch when possible
    func extractForReview(_ url: URL) async throws -> ExtractionResult {
        if ["arxiv.org", "www.arxiv.org"].contains(url.host?.lowercased()), url.path.hasPrefix("/abs/"),
           var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            parts.path = "/pdf/" + String(url.path.dropFirst(5))
            parts.query = nil
            parts.fragment = nil
            if let pdf = parts.url, let result = try? await extractContentWithMetadata(from: pdf, refresh: true) { return result }
            try Task.checkCancellation()
        }
        return try await extractContentWithMetadata(from: url, refresh: true)
    }

    func extractContentWithMetadata(from url: URL, refresh: Bool = false) async throws -> ExtractionResult {
        // Fetch once and extract both content and metadata
        var request = URLRequest(url: url)
        if refresh { request.cachePolicy = .reloadIgnoringLocalCacheData }
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30.0
        
        // Wrap in timeout to prevent indefinite hangs (35 second absolute timeout)
        let (data, response): (Data, URLResponse) = try await withThrowingTaskGroup(of: (Data, URLResponse).self) { group in
            // Network request task
            group.addTask {
                let (file, response) = try await URLSession.shared.download(for: request)
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size <= 48 * 1024 * 1024 else { throw ContentExtractionError.sourceTooLarge }
                return (try Data(contentsOf: file, options: .mappedIfSafe), response)
            }
            
            // Timeout task
            group.addTask {
                try await Task.sleep(nanoseconds: 35_000_000_000) // 35 seconds
                throw URLError(.timedOut)
            }
            
            // Wait for whichever completes first
            guard let result = try await group.next() else {
                throw URLError(.unknown)
            }
            
            group.cancelAll() // Cancel remaining tasks
            return result
        }
        
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw ContentExtractionError.httpError
        }
        
        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? ""
        
        // Handle PDF content type (check both content-type header and URL)
        if contentType.contains("application/pdf") || 
           contentType.contains("pdf") ||
           url.pathExtension.lowercased() == "pdf" || 
           url.absoluteString.lowercased().contains(".pdf") {
            // Try to extract text from the PDF data we already fetched
            if let pdfText = PDFExtractor.extractText(from: data), !pdfText.isEmpty {
                return ExtractionResult(
                    content: pdfText,
                    metadata: createBasicMetadata(from: url),
                    fullTextPDF: true
                )
            } else {
                // For ArXiv PDFs, suggest using the abstract page instead
                if url.host?.contains("arxiv.org") == true && url.path.contains("/pdf/") {
                    // Extract paper ID from path (e.g., /pdf/2510.17800 -> 2510.17800)
                    let paperId = url.pathComponents.last?.replacingOccurrences(of: ".pdf", with: "") ?? ""
                    if !paperId.isEmpty, let abstractURL = URL(string: "https://arxiv.org/abs/\(paperId)") {
                        return try await extractContentWithMetadata(from: abstractURL)
                    }
                }
                // PDF extraction failed - provide helpful error
                throw ContentExtractionError.pdfExtractionFailed
            }
        }
        
        // Handle HTML content
        if contentType.contains("text/html") {
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw ContentExtractionError.invalidData
            }
            
            // Extract content based on URL type (use already fetched HTML)
            let content: String
            if url.host?.contains("arxiv.org") == true {
                content = try await extractArXivContent(url: url, existingHTML: html)
            } else if KnowledgeIndex.category(url) == "Code Repository" {
                content = try await extractGitHubContent(url: url, existingHTML: html)
            } else if url.host?.contains("medium.com") == true {
                content = try await extractMediumContent(url: url, existingHTML: html)
            } else if url.host?.contains("twitter.com") == true || url.host?.contains("x.com") == true {
                content = try await extractTwitterContent(url: url, existingHTML: html)
            } else if url.host?.contains("youtube.com") == true || url.host?.contains("youtu.be") == true {
                content = try await extractYouTubeContent(url: url, existingHTML: html)
            } else if url.host?.contains("linkedin.com") == true {
                content = try await extractLinkedInContent(url: url, existingHTML: html)
            } else if url.host?.contains("stackoverflow.com") == true || url.host?.contains("stackexchange.com") == true {
                content = try await extractStackOverflowContent(url: url, existingHTML: html)
            } else if url.host?.contains("producthunt.com") == true {
                content = try await extractProductHuntContent(url: url, existingHTML: html)
            } else if url.host?.contains("reddit.com") == true {
                content = try await extractRedditContent(url: url, existingHTML: html)
            } else if url.host?.contains("wikipedia.org") == true {
                content = try await extractWikipediaContent(url: url, existingHTML: html)
            } else if url.host?.contains("substack.com") == true {
                content = try await extractSubstackContent(url: url, existingHTML: html)
            } else if url.host?.contains("notion.so") == true {
                content = try await extractNotionContent(url: url, existingHTML: html)
            } else if url.host?.contains("docs.google.com") == true {
                content = try await extractGoogleDocsContent(url: url, existingHTML: html)
            } else {
                // Use the fetched HTML
                var extractedContent = ContentParser.extractMainContent(from: html)
                if extractedContent.isEmpty {
                    // Fallback 1: try extracting all <p> tags
                    extractedContent = extractParagraphContent(from: html)
                }
                if extractedContent.isEmpty {
                    // Fallback 2: try JSON-LD structured data
                    extractedContent = extractJSONLDContent(from: html)
                }
                if extractedContent.isEmpty {
                    // Fallback 3: use title and description
                    var fallbackContent = ""
                    if let title = ContentParser.extractTitle(from: html) {
                        fallbackContent += title + "\n\n"
                    }
                    if let desc = ContentParser.extractMetaDescription(from: html) {
                        fallbackContent += desc + "\n\n"
                    }
                    if fallbackContent.isEmpty { throw ContentExtractionError.invalidData }
                    extractedContent = fallbackContent
                }
                // Apply content quality check
                extractedContent = ensureContentQuality(extractedContent, html: html)
                content = extractedContent
            }
            
            // Extract metadata from the same HTML
            let metadata = extractMetadata(from: html, url: url, contentType: contentType)
            
            return ExtractionResult(content: content, metadata: metadata)
        } else {
            // Non-HTML content (plain text, JSON, etc.)
            let content: String
            if let text = String(data: data, encoding: .utf8) {
                content = text
            } else {
                throw ContentExtractionError.invalidData
            }
            
            return ExtractionResult(
                content: content,
                metadata: createBasicMetadata(from: url)
            )
        }
    }
    
    private func extractMetadata(from html: String, url: URL, contentType: String?) -> ContentMetadata {
        let pageTitle = ContentParser.extractTitle(from: html)
        let metaDescription = ContentParser.extractMetaDescription(from: html)
        let openGraphTitle = ContentParser.extractOpenGraphTag(from: html, property: "og:title")
        let openGraphDescription = ContentParser.extractOpenGraphTag(from: html, property: "og:description")
        let openGraphType = ContentParser.extractOpenGraphTag(from: html, property: "og:type")
        let author = ContentParser.extractAuthor(from: html)
        let publishedDate = ContentParser.extractPublishedDate(from: html)
        let keywords = ContentParser.extractKeywords(from: html)
        
        return ContentMetadata(
            url: url,
            pageTitle: pageTitle,
            metaDescription: metaDescription,
            openGraphTitle: openGraphTitle,
            openGraphDescription: openGraphDescription,
            openGraphType: openGraphType,
            author: author,
            publishedDate: publishedDate,
            keywords: keywords,
            domain: url.host,
            pathComponents: url.pathComponents.filter { $0 != "/" },
            contentType: contentType
        )
    }
    
    private func createBasicMetadata(from url: URL) -> ContentMetadata {
        return ContentMetadata(
            url: url,
            pageTitle: nil,
            metaDescription: nil,
            openGraphTitle: nil,
            openGraphDescription: nil,
            openGraphType: nil,
            author: nil,
            publishedDate: nil,
            keywords: [],
            domain: url.host,
            pathComponents: url.pathComponents.filter { $0 != "/" },
            contentType: nil
        )
    }
    
    private func extractArXivContent(url: URL, existingHTML: String? = nil) async throws -> String {
        // ArXiv paper extraction - parse HTML to get title, authors, abstract
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            let (data, response) = try await URLSession.shared.data(from: url)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw ContentExtractionError.httpError
            }

            guard let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.invalidData
            }
            html = fetchedHtml
        }
        
        // Extract ArXiv-specific content
        var content = ""
        
        // Extract title
        if let title = extractArXivField(from: html, field: "Title") {
            content += "Title: \(title)\n\n"
        }
        
        // Extract authors
        if let authors = extractArXivField(from: html, field: "Authors") {
            content += "Authors: \(authors)\n\n"
        }
        
        // Extract abstract
        if let abstract = extractArXivAbstract(from: html) {
            content += "Abstract:\n\(abstract)\n\n"
        }
        
        // Extract main content
        let mainContent = ContentParser.extractMainContent(from: html)
        if !mainContent.isEmpty {
            content += mainContent
        }
        
        return content.isEmpty ? ContentParser.extractMainContent(from: html) : content
    }
    
    private func extractArXivField(from html: String, field: String) -> String? {
        // ArXiv uses specific HTML structure
        let pattern = "<div[^>]*class=['\"]abs-subject['\"]>.*?<span[^>]*class=['\"]descriptor['\"]>\(field):</span>([^<]+)</div>"
        if let range = html.range(of: pattern, options: [String.CompareOptions.regularExpression, String.CompareOptions.caseInsensitive]) {
            let match = String(html[range])
            if let contentMatch = match.range(of: "</span>([^<]+)</div>", options: String.CompareOptions.regularExpression) {
                var content = String(match[contentMatch])
                content = content.replacingOccurrences(of: "</span>", with: "")
                content = content.replacingOccurrences(of: "</div>", with: "")
                return content.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            }
        }
        return nil
    }
    
    private func extractArXivAbstract(from html: String) -> String? {
        // Extract abstract block
        let pattern = "(?s)<blockquote[^>]*class=['\"]abstract[^>]*>(.*?)</blockquote>"
        if let range = html.range(of: pattern, options: [String.CompareOptions.regularExpression, String.CompareOptions.caseInsensitive]) {
            let match = String(html[range])
            let cleaned = match
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: String.CompareOptions.regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: String.CompareOptions.regularExpression)
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
        return nil
    }
    
    private func extractGitHubContent(url: URL, existingHTML: String? = nil) async throws -> String {
        // GitHub repo - extract README using GitHub API or HTML parsing
        var content = ""
        
        // Try to construct GitHub API URL
        let pathComponents = url.pathComponents
        if pathComponents.count >= 3 {
            let owner = pathComponents[1]
            let repo = pathComponents[2]
            
            // Try API first for comprehensive data
            do {
                // Fetch multiple API endpoints for comprehensive data
                var repositoryInfo = ""
                
                // 1. Get repository metadata
                let repoAPIURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)")!
                var request = URLRequest(url: repoAPIURL)
                request.setValue("application/vnd.github.v3+json", forHTTPHeaderField: "Accept")
                
                if let (data, response) = try? await URLSession.shared.data(for: request),
                   let httpResponse = response as? HTTPURLResponse,
                   (200...299).contains(httpResponse.statusCode),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    
                    // Extract repository information
                    if let description = json["description"] as? String, !description.isEmpty {
                        repositoryInfo += "Repository: \(owner)/\(repo)\n"
                        repositoryInfo += "Description: \(description)\n\n"
                    } else {
                        repositoryInfo += "Repository: \(owner)/\(repo)\n\n"
                    }
                    
                    // Add topics if available
                    if let topics = json["topics"] as? [String], !topics.isEmpty {
                        repositoryInfo += "Topics: \(topics.joined(separator: ", "))\n\n"
                    }
                    
                    // Add stars and language info
                    if let stars = json["stargazers_count"] as? Int {
                        repositoryInfo += "⭐ Stars: \(stars)\n"
                    }
                    if let language = json["language"] as? String {
                        repositoryInfo += "Language: \(language)\n"
                    }
                    repositoryInfo += "\n"
                }
                
                // 2. Get README content
                let readmeAPIURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/readme")!
                var readmeRequest = URLRequest(url: readmeAPIURL)
                readmeRequest.setValue("application/vnd.github.v3.raw", forHTTPHeaderField: "Accept")
                
                if let (readmeData, readmeResponse) = try? await URLSession.shared.data(for: readmeRequest),
                   let httpResponse = readmeResponse as? HTTPURLResponse,
                   (200...299).contains(httpResponse.statusCode),
                   let readme = String(data: readmeData, encoding: .utf8) {
                    content = repositoryInfo + "README:\n\n" + readme
                    return content
                }
            }
        }
        
        // Fallback: Parse HTML for README and description
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.timeoutInterval = 30.0

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode) else {
                throw ContentExtractionError.httpError
            }

            guard let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.invalidData
            }
            html = fetchedHtml
        }
        
        // Extract repository title and description from HTML
        var htmlContent = "GitHub Repository\n\n"
        
        // Try to extract the repository description from meta tags
        if let description = extractMetaTagContent(from: html, property: "og:description") {
            htmlContent += "Description: \(description)\n\n"
        }
        
        // Extract README content - look for common readme patterns
        let readmePatterns = [
            "<div[^>]*data-testid=['\"]readme['\"][^>]*>([\\s\\S]*?)</div>",
            "<article[^>]*class=['\"]markdown-body['\"][^>]*>([\\s\\S]*?)</article>",
            "<div[^>]*id=['\"]readme['\"][^>]*>([\\s\\S]*?)</div>",
            "<section[^>]*class=['\"]Box-row['\"][^>]*>([\\s\\S]*?)</section>"
        ]
        
        var readmeFound = false
        for pattern in readmePatterns {
            if let range = html.range(of: pattern, options: [String.CompareOptions.regularExpression, String.CompareOptions.caseInsensitive]) {
                let readmeHTML = String(html[range])
                let readme = ContentParser.extractMainContent(from: readmeHTML)
                if !readme.isEmpty && readme.count > 100 {
                    htmlContent += "README:\n\n" + readme
                    readmeFound = true
                    break
                }
            }
        }
        
        // If no README found, try to extract main content
        if !readmeFound {
            let mainContent = ContentParser.extractMainContent(from: html)
            if !mainContent.isEmpty {
                htmlContent += "Content:\n\n" + mainContent
            } else {
                // Last resort: extract relevant sections from HTML
                if let aboutMatch = html.range(of: "About", options: String.CompareOptions.caseInsensitive) {
                    let startIndex = html.index(aboutMatch.lowerBound, offsetBy: -500, limitedBy: html.startIndex) ?? html.startIndex
                    let endIndex = html.index(aboutMatch.upperBound, offsetBy: 2000, limitedBy: html.endIndex) ?? html.endIndex
                    let section = String(html[startIndex..<endIndex])
                    htmlContent += ContentParser.extractMainContent(from: section)
                }
            }
        }
        
        return htmlContent.isEmpty ? html : htmlContent
    }
    
    private func extractMediumContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "Medium Article\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Title: \(title)\n\n"
        }
        
        if let author = ContentParser.extractAuthor(from: html) {
            content += "Author: \(author)\n\n"
        }
        
        if let date = ContentParser.extractPublishedDate(from: html) {
            content += "Published: \(date)\n\n"
        }
        
        // Extract article content
        let articlePatterns = [
            "<article[^>]*>(.*?)</article>",
            "<div[^>]*class=['\"][^'\"]*article-content[^'\"]*['\"][^>]*>(.*?)</div>",
            "<div[^>]*id=['\"]root['\"][^>]*>(.*?)</div>"
        ]
        
        for pattern in articlePatterns {
            if let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let articleHTML = String(html[range])
                let articleContent = ContentParser.extractMainContent(from: articleHTML)
                if !articleContent.isEmpty && articleContent.count > 200 {
                    content += articleContent
                    return content
                }
            }
        }
        
        return content + ContentParser.extractMainContent(from: html)
    }
    
    private func extractTwitterContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "Tweet/Post\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += title + "\n\n"
        }
        
        if let description = ContentParser.extractMetaDescription(from: html) {
            content += description + "\n\n"
        }
        
        // Extract tweet text from meta tags
        if let ogDescription = ContentParser.extractOpenGraphTag(from: html, property: "og:description") {
            content += ogDescription
        } else {
            content += ContentParser.extractMainContent(from: html)
        }
        
        return content
    }
    
    private func extractYouTubeContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "🎥 YouTube Video\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Title: \(title)\n\n"
        }
        
        if let description = ContentParser.extractMetaDescription(from: html) {
            content += "Description: \(description)\n\n"
        }
        
        // Extract channel and duration from structured data
        if let channelMatch = html.range(of: "\"author\":\\{\"name\":\"([^\"]+)\"", options: .regularExpression) {
            let match = String(html[channelMatch])
            if let nameRange = match.range(of: "\"name\":\"([^\"]+)\"", options: .regularExpression) {
                let name = String(match[nameRange]).replacingOccurrences(of: "\"name\":\"", with: "").replacingOccurrences(of: "\"", with: "")
                content += "Channel: \(name)\n\n"
            }
        }
        
        // Add full description
        content += ContentParser.extractMainContent(from: html)
        
        return content
    }
    
    private func extractLinkedInContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "💼 LinkedIn\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += title + "\n\n"
        }
        
        if let description = ContentParser.extractMetaDescription(from: html) {
            content += description + "\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractStackOverflowContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "❓ Stack Overflow\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Question: \(title)\n\n"
        }
        
        // Extract question and top answers
        let questionPatterns = [
            "<div[^>]*class=['\"]s-prose[^'\"]*['\"][^>]*>(.*?)</div>",
            "<div[^>]*id=['\"]question-header['\"][^>]*>(.*?)</div>"
        ]
        
        for pattern in questionPatterns {
            if let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                let questionHTML = String(html[range])
                let questionContent = ContentParser.extractMainContent(from: questionHTML)
                if !questionContent.isEmpty {
                    content += "Q: \(questionContent)\n\n"
                    break
                }
            }
        }
        
        // Extract top answer
        if let answerMatch = html.range(of: "<div[^>]*class=['\"]answer['\"][^>]*>(.*?)</div>", options: [.regularExpression, .caseInsensitive]) {
            let answerHTML = String(html[answerMatch])
            let answerContent = ContentParser.extractMainContent(from: answerHTML)
            if !answerContent.isEmpty {
                content += "A: \(answerContent)\n"
            }
        }
        
        return content
    }
    
    private func extractProductHuntContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "🚀 Product Hunt\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Product: \(title)\n\n"
        }
        
        if let description = ContentParser.extractMetaDescription(from: html) {
            content += "Description: \(description)\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractRedditContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "🔗 Reddit Post\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Title: \(title)\n\n"
        }
        
        if let description = ContentParser.extractMetaDescription(from: html) {
            content += description + "\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractWikipediaContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "📚 Wikipedia\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Article: \(title)\n\n"
        }
        
        // Extract main Wikipedia content
        if let mainMatch = html.range(of: "<div[^>]*id=['\"]mw-content-text['\"][^>]*>(.*?)</div>", options: [.regularExpression, .caseInsensitive]) {
            let mainHTML = String(html[mainMatch])
            let mainContent = ContentParser.extractMainContent(from: mainHTML)
            if !mainContent.isEmpty {
                content += mainContent
                return content
            }
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractSubstackContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "📰 Substack Article\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += "Title: \(title)\n\n"
        }
        
        if let author = ContentParser.extractAuthor(from: html) {
            content += "Author: \(author)\n\n"
        }
        
        if let date = ContentParser.extractPublishedDate(from: html) {
            content += "Published: \(date)\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractNotionContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "📝 Notion Page\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += title + "\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractGoogleDocsContent(url: URL, existingHTML: String? = nil) async throws -> String {
        let html: String
        if let existing = existingHTML {
            html = existing
        } else {
            var request = URLRequest(url: url)
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)

            guard let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let fetchedHtml = String(data: data, encoding: .utf8) else {
                throw ContentExtractionError.httpError
            }
            html = fetchedHtml
        }
        
        var content = "📄 Google Docs\n\n"
        
        if let title = ContentParser.extractTitle(from: html) {
            content += title + "\n\n"
        }
        
        content += ContentParser.extractMainContent(from: html)
        return content
    }
    
    private func extractWebContent(url: URL) async throws -> String {
        // General web content extraction
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30.0
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ContentExtractionError.httpError
        }
        
        guard (200...299).contains(httpResponse.statusCode) else {
            throw ContentExtractionError.httpError
        }
        
        // Detect content type
        let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? ""
        
        if contentType.contains("text/html") {
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw ContentExtractionError.invalidData
            }
            
            // Use ContentParser to extract main content
            var mainContent = ContentParser.extractMainContent(from: html)

            // Fallback strategies when main extraction fails
            if mainContent.isEmpty {
                // Fallback 1: try extracting all <p> tags
                mainContent = extractParagraphContent(from: html)
            }
            if mainContent.isEmpty {
                // Fallback 2: try JSON-LD structured data
                mainContent = extractJSONLDContent(from: html)
            }
            
            // Build comprehensive content
            var content = ""
            
            if let title = ContentParser.extractTitle(from: html) {
                content += "\(title)\n\n"
            }
            
            if let description = ContentParser.extractMetaDescription(from: html) {
                content += "\(description)\n\n"
            }
            
            if !mainContent.isEmpty {
                content += mainContent
            } else {
                // Fallback to raw HTML extraction
                content = html
            }
            
            // Apply content quality check
            content = ensureContentQuality(content, html: html)

            return content
        } else if contentType.contains("application/json") || contentType.contains("text/plain") {
            // Plain text or JSON content
            if let text = String(data: data, encoding: .utf8) {
                return text
            }
            throw ContentExtractionError.invalidData
        } else {
            // Unknown content type, try UTF-8
            if let text = String(data: data, encoding: .utf8) {
                return text
            }
            throw ContentExtractionError.invalidData
        }
    }
    
    private func extractMetaTagContent(from html: String, property: String) -> String? {
        // Extract Open Graph or meta tag content
        let patterns = [
            "<meta[^>]*property=['\"]og:\(property)['\"][^>]*content=['\"]([^'\"]*)['\"]",
            "<meta[^>]*content=['\"]([^'\"]*)['\"][^>]*property=['\"]og:\(property)['\"]"
        ]
        
        for pattern in patterns {
            if let range = html.range(of: pattern, options: String.CompareOptions.regularExpression) {
                let match = String(html[range])
                if let contentRange = match.range(of: "content=['\"]([^'\"]*)['\"]", options: String.CompareOptions.regularExpression) {
                    let content = String(match[contentRange])
                    let cleaned = content.replacingOccurrences(of: "content=['\"]", with: "").replacingOccurrences(of: "['\"]", with: "")
                    return cleaned.isEmpty ? nil : cleaned
                }
            }
        }
        return nil
    }

    // MARK: - Fallback Content Extraction

    /// Extract content from all <p> tags as a fallback when main extraction fails
    private func extractParagraphContent(from html: String) -> String {
        var paragraphs: [String] = []
        var searchRange = html.startIndex..<html.endIndex
        let pattern = "<p[^>]*>(.*?)</p>"

        while let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: searchRange) {
            let match = String(html[range])
            let text = match
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if text.count >= 20 {
                paragraphs.append(text)
            }

            searchRange = range.upperBound..<html.endIndex
        }

        let combined = paragraphs.joined(separator: "\n\n")
        return combined.count >= 100 ? combined : ""
    }

    /// Extract content from JSON-LD structured data as a fallback
    private func extractJSONLDContent(from html: String) -> String {
        let pattern = "<script[^>]*type=['\"]application/ld\\+json['\"][^>]*>(.*?)</script>"
        var allContent: [String] = []
        var searchRange = html.startIndex..<html.endIndex

        while let range = html.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: searchRange) {
            let jsonTag = String(html[range])
            // Strip script tags to get raw JSON
            let jsonString = jsonTag
                .replacingOccurrences(of: "<script[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "</script>", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)

            if let jsonData = jsonString.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                // Extract useful fields from JSON-LD
                var parts: [String] = []
                if let name = json["name"] as? String { parts.append("Name: \(name)") }
                if let headline = json["headline"] as? String { parts.append("Headline: \(headline)") }
                if let description = json["description"] as? String { parts.append(description) }
                if let articleBody = json["articleBody"] as? String { parts.append(articleBody) }
                if let text = json["text"] as? String { parts.append(text) }

                if !parts.isEmpty {
                    allContent.append(parts.joined(separator: "\n\n"))
                }
            }

            searchRange = range.upperBound..<html.endIndex
        }

        return allContent.joined(separator: "\n\n")
    }

    // MARK: - Content Quality Scoring

    /// Ensure extracted content meets minimum quality thresholds
    /// If content is below threshold, attempt additional fallback strategies
    private func ensureContentQuality(_ content: String, html: String) -> String {
        // Strip whitespace and count meaningful characters
        let meaningfulText = content
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Content must have at least 100 chars of meaningful text
        if meaningfulText.count >= 100 {
            return content
        }

        // Content is too short - try additional fallback strategies
        var enhanced = content

        // Try extracting paragraphs if not already done
        let paragraphContent = extractParagraphContent(from: html)
        if !paragraphContent.isEmpty && paragraphContent.count > enhanced.count {
            enhanced = enhanced.isEmpty ? paragraphContent : enhanced + "\n\n" + paragraphContent
        }

        // Try JSON-LD if not already done
        let jsonLDContent = extractJSONLDContent(from: html)
        if !jsonLDContent.isEmpty && !enhanced.contains(jsonLDContent.prefix(50)) {
            enhanced = enhanced.isEmpty ? jsonLDContent : enhanced + "\n\n" + jsonLDContent
        }

        return enhanced
    }
}

enum ContentExtractionError: LocalizedError {
    case invalidData
    case httpError
    case parsingError
    case sourceTooLarge
    case pdfExtractionFailed
    case arxivPdfNotExtractable(suggestedURL: URL)
    
    var errorDescription: String? {
        switch self {
        case .invalidData:
            return "Unable to decode the content. The data format may not be supported."
        case .httpError:
            return "Failed to fetch the content from the URL. Please check your internet connection and try again."
        case .parsingError:
            return "Unable to parse the content. The page structure may be unsupported."
        case .sourceTooLarge: return "The source exceeds the 48 MB reading limit. Its link is saved."
        case .pdfExtractionFailed:
            return "Unable to extract text from the PDF. The PDF may be encrypted, corrupted, or image-based (scanned)."
        case .arxivPdfNotExtractable(let suggestedURL):
            return "ArXiv PDF extraction failed. Try using the abstract page instead: \(suggestedURL.absoluteString)"
        }
    }
}

