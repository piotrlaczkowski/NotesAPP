import Foundation
import CryptoKit

enum NoteMarkdown {
    static func encode(_ note: Note) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        func field<T: Encodable>(_ name: String, _ value: T) throws -> String {
            "\(name): " + String(decoding: try encoder.encode(value), as: UTF8.self)
        }
        let iso = ISO8601DateFormatter()
        let created = iso.string(from: note.dateCreated)
        let fields = try [
            "notesapp: 2", field("id", note.id.uuidString), field("title", note.title),
            field("url", note.url?.absoluteString), field("tags", note.tags), field("category", note.category),
            field("date", String(created.prefix(10))), field("created", created), field("modified", iso.string(from: note.dateModified)),
            field("summary", note.summary), field("whatIsIt", note.whatIsIt), field("whyAdvantageous", note.whyAdvantageous),
            field("keyInsights", note.keyInsights), field("potentialApplications", note.potentialApplications),
            field("impactStatement", note.impactStatement), field("annotation", note.annotation),
            field("captureStage", note.captureStage), field("archived", note.archived ?? false),
            field("manualTags", note.manualTags), field("project", note.project), field("projectID", note.projectID),
            field("citations", note.citations), field("researchSlot", note.researchSlot), field("researchRequest", note.researchRequest),
            field("isPinned", note.isPinned), field("assessment", note.assessment)
        ]
        let sections = [("Summary", note.summary), ("Main contribution", note.whatIsIt ?? ""), ("Why keep it", note.whyAdvantageous ?? ""), ("Takeaways", note.keyInsights.map { "- " + $0 }.joined(separator: "\n")), ("Applications", note.potentialApplications), ("Impact", note.impactStatement), ("My note", note.annotation ?? "")]
        let evidence = [("Evidence", note.assessment?.evidence ?? []), ("Limitations", note.assessment?.limitations ?? [])]
            .map { ($0.0, $0.1.map { "- " + $0 }.joined(separator: "\n")) }
        let guide = note.assessment?.guide
        let actions = [("Problem", guide?.problem ?? ""), ("Approach", guide?.method ?? ""), ("Added value", guide?.addedValue ?? ""),
                       ("Try next", (guide?.nextSteps ?? []).joined(separator: "\n")), ("Open questions", (guide?.openQuestions ?? []).joined(separator: "\n"))]
        let brief = (sections + evidence + actions).filter { !$0.1.isEmpty }.map { "## \($0.0)\n\n\($0.1)" }.joined(separator: "\n\n")
        let link = note.url.map { "<\($0.absoluteString)>\n\n" } ?? ""
        let header = "---\n" + fields.joined(separator: "\n") + "\n---\n\n# " + note.title
        return [header, "\n\n", link, brief, "\n\n## Content\n\n<!-- notesapp:source -->\n", note.content].joined()
    }

    static func decode(_ markdown: String, revision: RemoteRevision) throws -> Note {
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        var body = text
        var fields = [String: String]()
        if text.hasPrefix("---\n"), let end = text.range(of: "\n---\n", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) {
            for line in text[text.index(text.startIndex, offsetBy: 4)..<end.lowerBound].split(separator: "\n") {
                if let colon = line.firstIndex(of: ":") {
                    fields[String(line[..<colon])] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
            body = String(text[end.upperBound...])
        }
        func value<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
            fields[key].flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
        }
        func string(_ key: String) -> String? {
            guard let raw = fields[key], !raw.isEmpty, raw != "null" else { return nil }
            return value(key, String.self) ?? raw.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        }
        let modern = fields["notesapp"] == "2"
        if modern, string("id").flatMap(UUID.init(uuidString:)) == nil { throw RepositoryError.invalidNote(revision.path) }
        let lines = body.components(separatedBy: "\n")
        let title = string("title") ?? lines.first(where: { $0.hasPrefix("# ") }).map { String($0.dropFirst(2)) } ?? (revision.path as NSString).lastPathComponent
        let legacyTags = string("tags")?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).components(separatedBy: ",").compactMap { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))).nonEmpty } ?? []
        let tags = value("tags", [String].self) ?? legacyTags
        let marker = modern ? "\n<!-- notesapp:source -->\n" : "\n## Content\n"
        let content: String
        if let markerRange = body.range(of: marker) {
            content = modern ? String(body[markerRange.upperBound...]) : body[markerRange.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        } else if modern { throw RepositoryError.invalidNote(revision.path) }
        else { content = body.trimmingCharacters(in: .whitespacesAndNewlines) }
        let summaryLines = lines.drop { $0 != "## Summary" }.dropFirst().drop { $0.isEmpty }
        let legacySummary = summaryLines.prefix { !$0.hasPrefix("**") && !$0.hasPrefix("## ") && $0 != "---" }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        let created = string("created").flatMap(iso.date) ?? string("date").flatMap { iso.date(from: String($0.prefix(10)) + "T00:00:00Z") } ?? Date(timeIntervalSince1970: 0)
        var note = Note(id: string("id").flatMap(UUID.init(uuidString:)) ?? stableID(revision.path),
                        title: title, summary: string("summary") ?? legacySummary.nonEmpty ?? String(content.prefix(240)),
                        content: content, url: string("url").flatMap(CaptureItem.webURL), tags: tags, category: string("category"),
                        whatIsIt: string("whatIsIt"), whyAdvantageous: string("whyAdvantageous"), keyInsights: value("keyInsights", [String].self) ?? [],
                        potentialApplications: string("potentialApplications") ?? "", impactStatement: string("impactStatement") ?? "",
                        dateCreated: created, dateModified: string("modified").flatMap(iso.date) ?? created, syncStatus: .synced)
        note.manualTags = value("manualTags", [String].self)
        note.project = value("project", ResearchProject.self)
        note.projectID = value("projectID", UUID.self)
        note.citations = value("citations", [ResearchCitation].self)
        note.researchSlot = string("researchSlot")
        note.researchRequest = string("researchRequest")
        note.isPinned = value("isPinned", Bool.self)
        note.assessment = value("assessment", SourceAssessment.self)
        note.annotation = string("annotation")
        note.captureStage = string("captureStage").flatMap(CaptureStage.init(rawValue:))
        note.archived = value("archived", Bool.self)
        note.remote = revision
        return note
    }

    static func stableID(_ path: String) -> UUID {
        let hex = SHA256.hash(data: Data(path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return UUID(uuidString: "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.suffix(12))")!
    }
}

enum RepositoryError: LocalizedError {
    case notConfigured, readOnly, invalidNote(String), conflicted, foreignRepository
    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Choose a GitHub owner, repository and branch in Settings."
        case .readOnly:
            #if os(macOS)
            if UserDefaults.standard.bool(forKey: GitHubAuth.cliPreference) {
                return "Your captures are saved on this Mac. Sign in to github.com with gh, or choose a GitHub token in Settings, to back them up."
            }
            #endif
            return "Your captures are saved on this device. Add a GitHub token with Contents write access in Settings to back them up."
        case .invalidNote(let path): return "Could not read the source at \(path)."
        case .conflicted: return "A source changed on both devices. Open its sync conflict in the library to keep both versions."
        case .foreignRepository: return "Some edits belong to a different repository. Select their original repository to sync them."
        }
    }
}
