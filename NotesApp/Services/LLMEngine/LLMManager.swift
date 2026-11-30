import Foundation

#if DEBUG
private func dbgTruncate(_ s: String, limit: Int = 500) -> String {
    if s.count <= limit { return s }
    let end = s.index(s.startIndex, offsetBy: limit)
    return String(s[..<end]) + "…"
}
#endif

@MainActor
class LLMManager: ObservableObject {
    static let shared = LLMManager()
    
    @Published var currentModel: String?
    @Published var isModelLoaded = false
    @Published var isLoading = false
    
    @Published var availableGeminiModels: [String] = []
    @Published var selectedGeminiModel: String? {
        didSet {
            // Persist selection and reconfigure service
            if let model = selectedGeminiModel {
                UserDefaults.standard.set(model, forKey: "geminiModelName")
                updateGeminiModelName(model)
            }
        }
    }

    @Published var useGemini: Bool = UserDefaults.standard.bool(forKey: "useGemini") {
        didSet {
            UserDefaults.standard.set(useGemini, forKey: "useGemini")
            refreshGeminiConfig()
            Task { await self.fetchGeminiModels() }
        }
    }

    // Convenience list for settings UI; can be bound directly to a Picker if desired
    @Published var availableModelChoices: [String] = []

    // Support for multiple specialized models
    private var extractionService: LLMService?
    private var chatService: LLMService?
    private var llmService: LLMService?  // Fallback/legacy support
    // private var geminiService: GeminiService? // Removed to fix lint error, GeminiService not in target
    private var geminiService: LLMService? // Use protocol type instead
    
    private let modelDownloader = ModelDownloader.shared
    
    // Track which models are loaded
    private var loadedExtractionModel: String?
    private var loadedChatModel: String?
    
    private init() {
        // Try to load specialized models first, then fallback to saved preference
        Task { @MainActor [weak self] in
            // Initialize Gemini service if configured
            self?.refreshGeminiConfig()
            

            // First try to load specialized models
            await self?.loadSpecializedModels()
            
            // If no specialized models loaded, use saved preference
            if self?.isModelLoaded == false {
                let savedModel = UserDefaults.standard.string(forKey: "selectedModel") ?? "LFM2-1.2B"
                await self?.loadModel(savedModel)
            }
        }
    }
    
    func refreshGeminiConfig() {
        let apiKey = KeychainHelper.geminiKey

        // Check if useGemini is explicitly set
        let useGeminiObj = UserDefaults.standard.object(forKey: "useGemini")
        let useGemini: Bool

        if let explicitSetting = useGeminiObj as? Bool {
            useGemini = explicitSetting
        } else {
            // Default to true if API key is present
            useGemini = !apiKey.isEmpty
            if useGemini {
                // Update the published property and UserDefaults
                DispatchQueue.main.async {
                    self.useGemini = true
                }
            }
        }
        
        if useGemini && !apiKey.isEmpty {
            let savedModel = UserDefaults.standard.string(forKey: "geminiModelName")
            self.selectedGeminiModel = savedModel
            geminiService = tryCreateGeminiService(apiKey: apiKey, modelName: savedModel)
            if geminiService != nil {
                print("✅ Gemini API configured successfully")
                if self.selectedGeminiModel == nil, let svc = geminiService as? IntegratedGeminiService {
                    self.selectedGeminiModel = svc.currentModelName
                }
            } else {
                print("ℹ️ Gemini not available in this target")
            }
        } else {
            geminiService = nil
            if !useGemini {
                print("ℹ️ Gemini disabled in settings")
            } else {
                print("ℹ️ Gemini API key not configured")
            }
        }
        
        isModelLoaded = (extractionService != nil || chatService != nil || llmService != nil || geminiService != nil)

        Task { @MainActor in
            self.availableModelChoices = self.availableGeminiModels.map { "Gemini: \($0)" }
        }
    }

    func tryCreateGeminiService(apiKey: String, modelName: String?) -> LLMService? {
        if let name = modelName, !name.isEmpty {
            return IntegratedGeminiService(apiKey: apiKey, modelName: name)
        } else {
            return IntegratedGeminiService(apiKey: apiKey)
        }
    }

    func fetchGeminiModels() async {
        let useGemini = UserDefaults.standard.bool(forKey: "useGemini")
        let apiKey = KeychainHelper.geminiKey
        guard useGemini, !apiKey.isEmpty else {
            await MainActor.run { self.availableGeminiModels = [] }
            return
        }
        do {
            let models = try await IntegratedGeminiService.listModels(apiKey: apiKey)
            await MainActor.run { self.availableGeminiModels = models }
        } catch {
            #if DEBUG
            print("❌ Failed to fetch Gemini models: \(error)")
            #endif
            await MainActor.run { self.availableGeminiModels = [] }
        }
    }

    func ensureGeminiReady() async {
        if useGemini && !availableGeminiModels.isEmpty { return }
        await fetchGeminiModels()
    }

    func selectGeminiModel(_ modelName: String) {
        self.selectedGeminiModel = modelName
    }

    private func updateGeminiModelName(_ modelName: String) {
        // If a Gemini service exists, update its model name; otherwise it will be picked up on next refresh
        if let service = geminiService as? IntegratedGeminiService {
            service.updateModelName(modelName)
        }
    }
    
    func loadModel(_ modelName: String) async {
        isLoading = true
        defer { isLoading = false }
        
        // Check if model is downloaded
        let isDownloaded = await modelDownloader.isModelDownloaded(modelName)
        guard isDownloaded else {
            // Model needs to be downloaded first
            return
        }
        
        // Get model path
        guard let modelPath = await modelDownloader.getModelPath(for: modelName) else {
            return
        }
        let pathString = modelPath.path
        
        // Create and load service
        let service = MLCLLMService()
        
        do {
            try await service.loadModel(modelPath: pathString)
            
            // Determine which service to assign based on model type
            if modelName.contains("Extract") {
                extractionService = service
                loadedExtractionModel = modelName
            } else if modelName.contains("RAG") {
                chatService = service
                loadedChatModel = modelName
            } else {
                // General purpose model - use as fallback
                llmService = service
                currentModel = modelName
            }
            
            // Update loaded status if we have at least one model
            isModelLoaded = (extractionService != nil || chatService != nil || llmService != nil || geminiService != nil)
            
            // Save model preference asynchronously to avoid blocking
            Task.detached(priority: .utility) {
                UserDefaults.standard.set(modelName, forKey: "selectedModel")
            }
        } catch {
            print("Error loading model: \(error)")
            isModelLoaded = (geminiService != nil)
        }
    }
    
    /// Load specialized models for extraction and chat tasks
    func loadSpecializedModels() async {
        let extractionModel = ModelConfig.recommendedModel(for: .extraction)
        let ragModel = ModelConfig.recommendedModel(for: .rag)
        
        // Loading the library only uses models explicitly installed in Settings.
        if await modelDownloader.isModelDownloaded(extractionModel) {
            await loadModel(extractionModel)
        }
        
        if await modelDownloader.isModelDownloaded(ragModel) {
            await loadModel(ragModel)
        }
        
        // If no specialized models loaded, fallback to general model
        if extractionService == nil && chatService == nil {
            let generalModel = ModelConfig.recommendedModel(for: .general)
            if await modelDownloader.isModelDownloaded(generalModel) {
                await loadModel(generalModel)
            }
        }
    }
    
    /// Download a model with progress tracking
    private func downloadModel(_ modelName: String) async {
        // Check if already downloaded first
        if await modelDownloader.isModelDownloaded(modelName) {
            print("✅ Model \(modelName) already downloaded")
            return
        }
        
        do {
            var lastProgress: Double = 0
            try await modelDownloader.download(model: modelName) { progress in
                // Only print significant progress updates
                let roundedProgress = (progress * 10).rounded() / 10
                if abs(roundedProgress - lastProgress) >= 0.1 {
                    print("📥 Downloading \(modelName): \(Int(progress * 100))%")
                    lastProgress = roundedProgress
                }
            }
            print("✅ Successfully downloaded \(modelName)")
        } catch {
            // Handle "download already in progress" gracefully
            if let error = error as? ModelDownloadError,
               case .networkError(let message) = error,
               message.contains("already in progress") {
                print("⏳ Download already in progress for \(modelName), waiting...")
                // Wait for download to complete
                var attempts = 0
                while !(await modelDownloader.isModelDownloaded(modelName)) && attempts < 120 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000) // Wait 1 second
                    attempts += 1
                }
                if await modelDownloader.isModelDownloaded(modelName) {
                    print("✅ Model \(modelName) downloaded by concurrent request")
                } else {
                    print("❌ Timeout waiting for \(modelName) download")
                }
            } else {
                print("❌ Failed to download \(modelName): \(error.localizedDescription)")
            }
        }
    }
    
    func analyzeContent(_ content: String, metadata: ContentMetadata? = nil) async throws -> NoteAnalysis {
        // 1. Use Gemini if enabled (User preference)
        if let gemini = geminiService {
            return try await gemini.analyzeContent(content: content, metadata: metadata)
        }

        // 2. Prefer extraction-specific local model
        if let extractionService = extractionService {
            do {
                let base = try await extractionService.analyzeContent(content: content, metadata: metadata)
                let validated = validate(base)
                return try await repairMissingFields(using: extractionService, base: validated, content: content, metadata: metadata)
            } catch {
                // Fallback: use chat response with strict JSON prompt and coerce
                return try await analyzeViaChatFallback(service: extractionService, content: content, metadata: metadata)
            }
        }
        
        // 3. Fallback to general local model
        if let service = llmService {
            do {
                let base = try await service.analyzeContent(content: content, metadata: metadata)
                let validated = validate(base)
                return try await repairMissingFields(using: service, base: validated, content: content, metadata: metadata)
            } catch {
                return try await analyzeViaChatFallback(service: service, content: content, metadata: metadata)
            }
        }
        
        throw LLMError(message: "No model loaded")
    }
    
    func generateChatResponse(prompt: String, context: String?) async throws -> String {
        // 1. Use Gemini if enabled (User preference)
        if let gemini = geminiService {
            return try await gemini.generateChatResponse(prompt: prompt, context: context)
        }

        // 2. Prefer RAG-specific local model for chat
        if let chatService = chatService {
            return try await chatService.generateChatResponse(prompt: prompt, context: context)
        }
        
        // 3. Fallback to general local model
        if let service = llmService {
            return try await service.generateChatResponse(prompt: prompt, context: context)
        }
        
        throw LLMError(message: "No model loaded")
    }
    
    func generateChatResponseStream(prompt: String, context: String?) -> AsyncThrowingStream<String, Error> {
        // 1. Use Gemini if enabled (User preference)
        if let gemini = geminiService {
            return gemini.generateChatResponseStream(prompt: prompt, context: context)
        }

        // 2. Prefer RAG-specific local model for streaming chat
        if let chatService = chatService {
            return chatService.generateChatResponseStream(prompt: prompt, context: context)
        }
        
        // 3. Fallback to general local model
        if let service = llmService {
            return service.generateChatResponseStream(prompt: prompt, context: context)
        }
        
        return AsyncThrowingStream { continuation in
            continuation.finish(throwing: LLMError(message: "No model loaded"))
        }
    }
    
    /// Generate a LinkedIn post from note summaries
    func generateLinkedInPost(noteSummaries: [String], topic: String? = nil) async throws -> String {
        // Determine which service to use (prioritizing Gemini if enabled)
        let service: LLMService
        if let s = geminiService {
            service = s
        } else if let s = chatService {
            service = s
        } else if let s = llmService {
            service = s
        } else {
            throw LLMError(message: "No model loaded")
        }
        
        let summariesText = noteSummaries.map { "- \($0)" }.joined(separator: "\n")
        let topicContext = topic != nil ? "Focus on the topic: \(topic!)" : "Create a general update based on these notes."
        
        let prompt = """
        You are a social media expert specializing in LinkedIn content. \
        Create an engaging LinkedIn post\(topicContext) based on these \(noteSummaries.count) recent interesting findings. \
        
        CRITICAL REQUIREMENTS:
        1. Include ALL \(noteSummaries.count) findings in your post - do not skip any
        2. For each finding, include:
           - The title or main topic
           - A brief summary of what it is
           - Why it's important, interesting, or useful
        3. Explain the significance and value of each finding
        4. Make connections between findings if relevant
        5. Keep the tone professional yet engaging and conversational
        
        The post should highlight the most interesting insights from each finding, explain why they matter, \
        and be suitable for sharing on LinkedIn. Format as a complete LinkedIn post with proper structure. \
        Include relevant hashtags at the end.
        
        Ensure each of the \(noteSummaries.count) findings gets proper attention and explanation.
        """
        
        return try await service.generateChatResponse(prompt: prompt, context: summariesText)
    }
    
    var service: LLMService? {
        llmService
    }

    // MARK: - Local Pipeline Fallback Utilities
    private func analyzeViaChatFallback(service: LLMService, content: String, metadata: ContentMetadata?) async throws -> NoteAnalysis {
        let prompt = buildStrictExtractionPrompt(content: content, metadata: metadata)
        let response = try await service.generateChatResponse(prompt: prompt, context: nil)

        #if DEBUG
        print("🔵 Local RAW length: \(response.count)")
        print("🔵 Local RAW head:\n\(dbgTruncate(response))")
        #endif

        let json = cleanJsonStringForManager(response)

        #if DEBUG
        print("🟣 Local cleaned JSON length: \(json.count)")
        print("🟣 Local cleaned head:\n\(dbgTruncate(json))")
        #endif

        let coerced = coerceAnalysisJSONForManager(from: json)

        do {
            let decoded = try JSONDecoder().decode(NoteAnalysis.self, from: Data(coerced.utf8))
            #if DEBUG
            print("✅ Local decode success")
            print("📄 Decoded summary: title='\(decoded.title)', category='\(decoded.category ?? "nil")', tags=\(decoded.tags.count)")
            #endif
            return validate(decoded)
        } catch {
            #if DEBUG
            print("❌ Local decode error: \(error)")
            print("❌ Local coerced head:\n\(dbgTruncate(coerced))")
            #endif
            throw error
        }
    }

    private func buildStrictExtractionPrompt(content: String, metadata: ContentMetadata?) -> String {
        let metaText: String
        if let metadata {
            if let describable = metadata as? CustomStringConvertible { metaText = describable.description }
            else if let data = try? JSONEncoder().encode(metadata), let text = String(data: data, encoding: String.Encoding.utf8) { metaText = text }
            else { metaText = "None" }
        } else {
            metaText = "None"
        }
        return """
        You are a content analyst helping users understand WHY content is valuable and HOW it can impact them.

        Analyze this content and return ONLY valid JSON with these exact fields:

        {
          "title": "A clear, descriptive title",
          "summary": "2-3 sentences explaining what this content covers",
          "whatIsIt": "Start with: 'A [type] about [topic] that [unique value proposition]'. Be specific about what makes this content unique.",
          "whyAdvantageous": "Explain in 2-3 sentences: What problem does this solve? What opportunity does it create? Why should someone care about this NOW?",
          "keyInsights": ["insight1", "insight2", "insight3"],
          "potentialApplications": "How can the reader apply this? What actions can they take? What projects or work could benefit?",
          "impactStatement": "One powerful sentence: 'This matters because...' focusing on the transformative potential",
          "category": "One of: Research Paper, Code Repository, Tutorial, Article, Documentation, News, Video, Podcast, Book, General",
          "tags": ["tag1", "tag2", "tag3", "tag4", "tag5"]
        }

        CRITICAL REQUIREMENTS:
        - whatIsIt: Must be specific and highlight what makes this content unique or different
        - whyAdvantageous: Focus on ACTIONABLE benefits - what can someone DO with this knowledge
        - keyInsights: 3-5 main takeaways that capture the essence - be concrete, not vague
        - potentialApplications: Be specific about use cases, projects, or scenarios where this applies
        - impactStatement: Make it memorable - why will the reader's life/work be better after reading this
        - category MUST be one of the listed options
        - tags: 3-5 relevant keywords (array of strings)
        - Return ONLY the JSON object (no prose, no code fences)

        CONTENT:
        \(content.prefix(12000))

        METADATA:
        \(metaText)
        """
    }

    private func cleanJsonStringForManager(_ string: String) -> String {
        var cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("```json") { cleaned = String(cleaned.dropFirst("```json".count)) }
        if cleaned.hasPrefix("```") { cleaned = String(cleaned.dropFirst(3)) }
        if cleaned.hasSuffix("```") { cleaned = String(cleaned.dropLast(3)) }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func coerceAnalysisJSONForManager(from raw: String) -> String {
        func decodeObject(_ data: Data) -> [String: Any]? { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
        var text = cleanJsonStringForManager(raw)
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{") {
            if let s = text.firstIndex(of: "{"), let e = text.lastIndex(of: "}") { text = String(text[s...e]) }
        }
        guard let data = text.data(using: String.Encoding.utf8), var obj = decodeObject(data) else {
            return minimalCoercedJSONStringForManager(from: [:])
        }
        if obj["summary"] == nil, let desc = obj["description"] as? String { obj["summary"] = desc }
        if obj["whatIsIt"] == nil, let what = obj["what_is_it"] as? String { obj["whatIsIt"] = what }
        if obj["whyAdvantageous"] == nil, let why = obj["why"] as? String { obj["whyAdvantageous"] = why }
        if obj["title"] == nil, let t = obj["name"] as? String { obj["title"] = t }
        let allowed = ["Research Paper","Code Repository","Tutorial","Article","Documentation","News","Video","Podcast","Book","General"]
        if let cat = obj["category"] as? String, !allowed.contains(cat) {
            let lower = cat.lowercased()
            if lower.contains("paper") { obj["category"] = "Research Paper" }
            else if lower.contains("repo") || lower.contains("code") { obj["category"] = "Code Repository" }
            else if lower.contains("tutorial") || lower.contains("how-to") { obj["category"] = "Tutorial" }
            else if lower.contains("doc") { obj["category"] = "Documentation" }
            else if lower.contains("news") { obj["category"] = "News" }
            else if lower.contains("video") { obj["category"] = "Video" }
            else if lower.contains("podcast") { obj["category"] = "Podcast" }
            else if lower.contains("book") { obj["category"] = "Book" }
            else { obj["category"] = "General" }
        } else if obj["category"] == nil { obj["category"] = "General" }
        if let tags = obj["tags"] as? [Any] {
            let strings = tags.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            obj["tags"] = Array(strings.prefix(5))
        } else if let tagsStr = obj["tags"] as? String {
            let parts = tagsStr.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            obj["tags"] = Array(parts.prefix(5))
        } else {
            obj["tags"] = []
        }

        #if DEBUG
        var repaired: [String] = []
        if obj["summary"] == nil, obj["description"] is String { repaired.append("description→summary") }
        if obj["whatIsIt"] == nil, obj["what_is_it"] is String { repaired.append("what_is_it→whatIsIt") }
        if obj["whyAdvantageous"] == nil, obj["why"] is String { repaired.append("why→whyAdvantageous") }
        if obj["title"] == nil, obj["name"] is String { repaired.append("name→title") }
        print("🧩 Local coercion repairedKeys: \(repaired)")
        if let cat = obj["category"] as? String { print("🧩 Local category now: \(cat)") }
        if let t = obj["tags"] { print("🧩 Local tags type: \(type(of: t))") }
        #endif

        if obj["title"] == nil { obj["title"] = "Untitled" }
        if obj["summary"] == nil { obj["summary"] = "" }
        if obj["whatIsIt"] == nil { obj["whatIsIt"] = "" }
        if obj["whyAdvantageous"] == nil { obj["whyAdvantageous"] = "" }
        // Handle new enhanced fields
        if let insights = obj["keyInsights"] as? [Any] {
            let strings = insights.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            obj["keyInsights"] = Array(strings.prefix(5))
        } else if obj["keyInsights"] == nil || !(obj["keyInsights"] is [String]) {
            obj["keyInsights"] = [String]()
        }
        if obj["potentialApplications"] == nil { obj["potentialApplications"] = "" }
        if obj["impactStatement"] == nil { obj["impactStatement"] = "" }
        if let out = try? JSONSerialization.data(withJSONObject: obj, options: []), let outStr = String(data: out, encoding: String.Encoding.utf8) {
            #if DEBUG
            print("🟢 Local coerced JSON length: \(outStr.count)")
            print("🟢 Local coerced head:\n\(dbgTruncate(outStr))")
            #endif
            return outStr
        }
        return minimalCoercedJSONStringForManager(from: obj)
    }

    private func minimalCoercedJSONStringForManager(from obj: [String: Any]) -> String {
        let title = (obj["title"] as? String) ?? "Untitled"
        let summary = (obj["summary"] as? String) ?? ""
        let whatIsIt = (obj["whatIsIt"] as? String) ?? ""
        let whyAdvantageous = (obj["whyAdvantageous"] as? String) ?? ""
        let keyInsights = (obj["keyInsights"] as? [String]) ?? []
        let potentialApplications = (obj["potentialApplications"] as? String) ?? ""
        let impactStatement = (obj["impactStatement"] as? String) ?? ""
        let category = (obj["category"] as? String) ?? "General"
        let tags = (obj["tags"] as? [String]) ?? []
        let safeTags = try? JSONSerialization.data(withJSONObject: tags, options: [])
        let tagsStr = String(data: safeTags ?? Data("[]".utf8), encoding: String.Encoding.utf8) ?? "[]"
        let safeInsights = try? JSONSerialization.data(withJSONObject: keyInsights, options: [])
        let insightsStr = String(data: safeInsights ?? Data("[]".utf8), encoding: String.Encoding.utf8) ?? "[]"
        return """
        {
          "title": "\(title.replacingOccurrences(of: "\"", with: "\\\""))",
          "summary": "\(summary.replacingOccurrences(of: "\"", with: "\\\""))",
          "whatIsIt": "\(whatIsIt.replacingOccurrences(of: "\"", with: "\\\""))",
          "whyAdvantageous": "\(whyAdvantageous.replacingOccurrences(of: "\"", with: "\\\""))",
          "keyInsights": \(insightsStr),
          "potentialApplications": "\(potentialApplications.replacingOccurrences(of: "\"", with: "\\\""))",
          "impactStatement": "\(impactStatement.replacingOccurrences(of: "\"", with: "\\\""))",
          "category": "\(category.replacingOccurrences(of: "\"", with: "\\\""))",
          "tags": \(tagsStr)
        }
        """
    }

    // MARK: - Validation
    private func validate(_ analysis: NoteAnalysis) -> NoteAnalysis {
        // Build sanitized fields without mutating the original (handles optionals safely)
        let title = analysis.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : analysis.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = analysis.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let whatIsIt = (analysis.whatIsIt ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let whyAdvantageous = (analysis.whyAdvantageous ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = ["Research Paper","Code Repository","Tutorial","Article","Documentation","News","Video","Podcast","Book","General"]
        let rawCategory = analysis.category ?? ""
        let category = allowed.contains(rawCategory) ? rawCategory : "General"
        let uniqueTags = Array(Set(analysis.tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).prefix(5)
        let keyInsights = analysis.keyInsights.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let potentialApplications = analysis.potentialApplications.trimmingCharacters(in: .whitespacesAndNewlines)
        let impactStatement = analysis.impactStatement.trimmingCharacters(in: .whitespacesAndNewlines)

        return NoteAnalysis(
            title: title,
            summary: summary,
            tags: Array(uniqueTags),
            category: category,
            whatIsIt: whatIsIt,
            whyAdvantageous: whyAdvantageous,
            keyInsights: Array(keyInsights.prefix(5)),
            potentialApplications: potentialApplications,
            impactStatement: impactStatement
        )
    }

    // MARK: - Batch Field Repair
    private func repairMissingFields(using service: LLMService, base: NoteAnalysis, content: String, metadata: ContentMetadata?) async throws -> NoteAnalysis {
        var title = sanitizeTitle(base.title)
        var summary = sanitizeString(base.summary)
        var whatIsIt = sanitizeString(base.whatIsIt)
        var whyAdvantageous = sanitizeString(base.whyAdvantageous)
        var keyInsights = base.keyInsights
        var potentialApplications = base.potentialApplications
        var impactStatement = base.impactStatement
        var category = sanitizeCategory(base.category)
        var tags = sanitizeTags(base.tags)

        // Collect which fields need repair
        var missingFields: [String] = []
        if title.isEmpty || title == "Untitled" { missingFields.append("title") }
        if summary.isEmpty { missingFields.append("summary") }
        if whatIsIt.isEmpty { missingFields.append("whatIsIt") }
        if whyAdvantageous.isEmpty { missingFields.append("whyAdvantageous") }
        if keyInsights.isEmpty { missingFields.append("keyInsights") }
        if potentialApplications.isEmpty { missingFields.append("potentialApplications") }
        if impactStatement.isEmpty { missingFields.append("impactStatement") }
        if category.isEmpty { missingFields.append("category") }
        if tags.isEmpty { missingFields.append("tags") }

        // If nothing needs repair, return as-is
        guard !missingFields.isEmpty else { return base }

        // Batch repair: single LLM call for all missing fields
        let fieldDescriptions = missingFields.map { field -> String in
            switch field {
            case "title": return "\"title\": \"A clear, descriptive title\""
            case "summary": return "\"summary\": \"2-3 sentences about what this is\""
            case "whatIsIt": return "\"whatIsIt\": \"Start with 'A [type] about [topic] that [value]'\""
            case "whyAdvantageous": return "\"whyAdvantageous\": \"Actionable benefits and use cases\""
            case "keyInsights": return "\"keyInsights\": [\"insight1\", \"insight2\", \"insight3\"]"
            case "potentialApplications": return "\"potentialApplications\": \"Specific projects and scenarios\""
            case "impactStatement": return "\"impactStatement\": \"This matters because...\""
            case "category": return "\"category\": \"One of: Research Paper, Code Repository, Tutorial, Article, Documentation, News, Video, Podcast, Book, General\""
            case "tags": return "\"tags\": [\"tag1\", \"tag2\", \"tag3\"]"
            default: return ""
            }
        }.filter { !$0.isEmpty }

        let repairPrompt = """
        Fill in the missing fields for this content. Return ONLY a valid JSON object with these fields:
        {
          \(fieldDescriptions.joined(separator: ",\n  "))
        }

        CONTENT:\n\(content.prefix(8000))

        Return ONLY the JSON object.
        """

        if let response = try? await service.generateChatResponse(prompt: repairPrompt, context: nil) {
            let cleaned = cleanJsonStringForManager(response)
            if let data = cleaned.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let v = obj["title"] as? String, !v.isEmpty { title = v }
                if let v = obj["summary"] as? String, !v.isEmpty { summary = v }
                if let v = obj["whatIsIt"] as? String, !v.isEmpty { whatIsIt = v }
                if let v = obj["whyAdvantageous"] as? String, !v.isEmpty { whyAdvantageous = v }
                if let v = obj["keyInsights"] as? [String], !v.isEmpty { keyInsights = v }
                if let v = obj["potentialApplications"] as? String, !v.isEmpty { potentialApplications = v }
                if let v = obj["impactStatement"] as? String, !v.isEmpty { impactStatement = v }
                if let v = obj["category"] as? String { category = sanitizeCategory(v) }
                if let v = obj["tags"] as? [String], !v.isEmpty { tags = sanitizeTags(v) }
            }
        }

        let dict: [String: Any] = [
            "title": title.isEmpty ? "Untitled" : title,
            "summary": summary,
            "whatIsIt": whatIsIt,
            "whyAdvantageous": whyAdvantageous,
            "keyInsights": Array(keyInsights.prefix(5)),
            "potentialApplications": potentialApplications,
            "impactStatement": impactStatement,
            "category": category.isEmpty ? "General" : category,
            "tags": tags
        ]
        let data = try JSONSerialization.data(withJSONObject: dict, options: [])
        let repaired = try JSONDecoder().decode(NoteAnalysis.self, from: data)
        return validate(repaired)
    }

    private func sanitizeTitle(_ s: String?) -> String {
        let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Untitled" : t
    }
    private func sanitizeString(_ s: String?) -> String {
        return (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func sanitizeCategory(_ s: String?) -> String {
        let allowed = ["Research Paper","Code Repository","Tutorial","Article","Documentation","News","Video","Podcast","Book","General"]
        let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if allowed.contains(t) { return t }
        let lower = t.lowercased()
        if lower.contains("paper") { return "Research Paper" }
        if lower.contains("repo") || lower.contains("code") { return "Code Repository" }
        if lower.contains("tutorial") || lower.contains("how-to") { return "Tutorial" }
        if lower.contains("doc") { return "Documentation" }
        if lower.contains("news") { return "News" }
        if lower.contains("video") { return "Video" }
        if lower.contains("podcast") { return "Podcast" }
        if lower.contains("book") { return "Book" }
        return "General"
    }
    private func sanitizeTags(_ arr: [String]) -> [String] {
        let trimmed = arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let unique = Array(Set(trimmed))
        return Array(unique.prefix(5))
    }
}
