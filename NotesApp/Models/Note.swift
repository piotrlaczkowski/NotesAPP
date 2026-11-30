import Foundation

struct Note: Identifiable, Codable, Equatable {
    let id: UUID
    var title: String
    var summary: String
    var content: String
    var url: URL?
    var tags: [String]
    var category: String?
    var whatIsIt: String?
    var whyAdvantageous: String?
    var keyInsights: [String]           // Main takeaways from the content
    var potentialApplications: String   // How this can be applied
    var impactStatement: String         // Why this matters/impact potential
    var dateCreated: Date
    var dateModified: Date
    var syncStatus: SyncStatus

    // Optional additions keep existing on-device libraries decodable.
    var annotation: String?
    var captureStage: CaptureStage?
    var archived: Bool?
    var remote: RemoteRevision?
    var wikiBrief: WikiBrief?
    var manualTags: [String]?
    var project: ResearchProject?
    var projectID: UUID?
    var citations: [ResearchCitation]?
    var researchSlot: String?
    var researchRequest: String?

    init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        content: String,
        url: URL? = nil,
        tags: [String] = [],
        category: String? = nil,
        whatIsIt: String? = nil,
        whyAdvantageous: String? = nil,
        keyInsights: [String] = [],
        potentialApplications: String = "",
        impactStatement: String = "",
        dateCreated: Date = Date(),
        dateModified: Date = Date(),
        syncStatus: SyncStatus = .pending
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.content = content
        self.url = url
        self.tags = tags
        self.category = category
        self.whatIsIt = whatIsIt
        self.whyAdvantageous = whyAdvantageous
        self.keyInsights = keyInsights
        self.potentialApplications = potentialApplications
        self.impactStatement = impactStatement
        self.dateCreated = dateCreated
        self.dateModified = dateModified
        self.syncStatus = syncStatus
    }

    // Custom Codable to ensure backward compatibility with existing persisted notes
    // where keyInsights/potentialApplications/impactStatement may be nil/missing
    enum CodingKeys: String, CodingKey {
        case id, title, summary, content, url, tags, category
        case whatIsIt, whyAdvantageous, keyInsights, potentialApplications, impactStatement
        case dateCreated, dateModified, syncStatus, annotation, captureStage, archived, remote, wikiBrief, manualTags, project, projectID, citations, researchSlot, researchRequest
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        content = try container.decode(String.self, forKey: .content)
        url = try container.decodeIfPresent(URL.self, forKey: .url)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        category = try container.decodeIfPresent(String.self, forKey: .category)
        whatIsIt = try container.decodeIfPresent(String.self, forKey: .whatIsIt)
        whyAdvantageous = try container.decodeIfPresent(String.self, forKey: .whyAdvantageous)
        // Backward compatibility: these were previously optional
        keyInsights = try container.decodeIfPresent([String].self, forKey: .keyInsights) ?? []
        potentialApplications = try container.decodeIfPresent(String.self, forKey: .potentialApplications) ?? ""
        impactStatement = try container.decodeIfPresent(String.self, forKey: .impactStatement) ?? ""
        dateCreated = try container.decode(Date.self, forKey: .dateCreated)
        dateModified = try container.decode(Date.self, forKey: .dateModified)
        syncStatus = try container.decodeIfPresent(SyncStatus.self, forKey: .syncStatus) ?? .pending
        annotation = try container.decodeIfPresent(String.self, forKey: .annotation)
        captureStage = try container.decodeIfPresent(CaptureStage.self, forKey: .captureStage)
        archived = try container.decodeIfPresent(Bool.self, forKey: .archived)
        remote = try container.decodeIfPresent(RemoteRevision.self, forKey: .remote)
        wikiBrief = try container.decodeIfPresent(WikiBrief.self, forKey: .wikiBrief)
        manualTags = try container.decodeIfPresent([String].self, forKey: .manualTags)
        project = try container.decodeIfPresent(ResearchProject.self, forKey: .project)
        projectID = try container.decodeIfPresent(UUID.self, forKey: .projectID)
        citations = try container.decodeIfPresent([ResearchCitation].self, forKey: .citations)
        researchSlot = try container.decodeIfPresent(String.self, forKey: .researchSlot)
        researchRequest = try container.decodeIfPresent(String.self, forKey: .researchRequest)
    }
}

enum SyncStatus: String, Codable {
    case synced
    case pending
    case conflict
    case error
}

struct NoteAnalysis: Codable {
    let title: String
    let summary: String
    let tags: [String]
    let category: String?
    let whatIsIt: String?           // What is this content (descriptive)
    let whyAdvantageous: String?    // Why is it advantageous/useful
    let keyInsights: [String]       // 3-5 main takeaways
    let potentialApplications: String   // How to apply this
    let impactStatement: String     // Why this matters

    // Custom init with default values for backwards compatibility
    init(
        title: String,
        summary: String,
        tags: [String],
        category: String? = nil,
        whatIsIt: String? = nil,
        whyAdvantageous: String? = nil,
        keyInsights: [String] = [],
        potentialApplications: String = "",
        impactStatement: String = ""
    ) {
        self.title = title
        self.summary = summary
        self.tags = tags
        self.category = category
        self.whatIsIt = whatIsIt
        self.whyAdvantageous = whyAdvantageous
        self.keyInsights = keyInsights
        self.potentialApplications = potentialApplications
        self.impactStatement = impactStatement
    }

    // Custom Codable for backward compat (these fields may be nil/missing in older data)
    enum CodingKeys: String, CodingKey {
        case title, summary, tags, category
        case whatIsIt, whyAdvantageous, keyInsights, potentialApplications, impactStatement
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decode(String.self, forKey: .title)
        summary = try container.decode(String.self, forKey: .summary)
        tags = try container.decodeIfPresent([String].self, forKey: .tags) ?? []
        category = try container.decodeIfPresent(String.self, forKey: .category)
        whatIsIt = try container.decodeIfPresent(String.self, forKey: .whatIsIt)
        whyAdvantageous = try container.decodeIfPresent(String.self, forKey: .whyAdvantageous)
        keyInsights = try container.decodeIfPresent([String].self, forKey: .keyInsights) ?? []
        potentialApplications = try container.decodeIfPresent(String.self, forKey: .potentialApplications) ?? ""
        impactStatement = try container.decodeIfPresent(String.self, forKey: .impactStatement) ?? ""
    }
}

enum CaptureStage: String, Codable {
    case queued, queuedEdited, extracted, enriched, curated
}

struct RemoteRevision: Codable, Equatable {
    let repository: String
    let path: String
    let sha: String
}

/// Written by the library workflow. Its input SHA ties a brief to the exact source revision.
struct WikiBrief: Codable, Equatable {
    let sourceSha: String
    let model: String?
    let summary: String
    let contribution: String
    let whyKeep: String
    let insights: [String]
    let topics: [String]
}

extension Note {
    var needsExtraction: Bool { captureStage == .queued || captureStage == .queuedEdited }
}

struct ResearchProject: Codable, Equatable {
    var question: String
    var cadence: ResearchCadence
    var discover: Bool
    var requestID: UUID?
    var searchQuery: String? = nil
}

enum ResearchCadence: String, Codable, CaseIterable {
    case manual, daily, weekly, monthly
    var label: String { self == .manual ? "On demand" : rawValue.capitalized }
}

struct ResearchCitation: Codable, Equatable {
    let title: String
    let url: URL
}
