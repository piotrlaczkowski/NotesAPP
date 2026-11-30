import Foundation

struct CaptureItem: Codable {
    let id: UUID
    let date: Date
    let url: URL?
    let text: String
    let tags: [String]?

    init(id: UUID = UUID(), date: Date = Date(), url: URL?, text: String = "", tags: [String] = []) {
        self.tags = tags.isEmpty ? nil : tags
        self.id = id
        self.date = date
        self.url = url
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func webURL(_ text: String) -> URL? {
        let candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard candidate.rangeOfCharacter(from: .whitespacesAndNewlines) == nil, let url = URL(string: candidate),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    static func identity(for url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        // Fragments can identify an individual post or section. Keep those, and signed URLs, intact.
        if !(parts.queryItems ?? []).contains(where: { $0.name.lowercased().contains("signature") }) {
            let kept = parts.queryItems?.filter {
                let key = $0.name.lowercased()
                return !key.hasPrefix("utm_") && !["fbclid", "gclid"].contains(key)
            }
            if kept?.count != parts.queryItems?.count { parts.queryItems = kept?.isEmpty == true ? nil : kept }
        }
        return parts.string ?? url.absoluteString
    }
}

enum CaptureInbox {
    static let group = "group.com.piotrlaczkowski.NotesApp"

    static func sharedDirectory() throws -> URL {
        #if os(macOS)
        let support: URL
        if Bundle.main.bundleURL.pathExtension == "appex" {
            support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        } else {
            support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers/com.piotrlaczkowski.NotesApp.ShareExtensionMac/Data/Library/Application Support")
        }
        return support.appendingPathComponent("NotesApp/CaptureInbox", isDirectory: true)
        #else
        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "The shared capture inbox is unavailable. Check the app group for the app and its share extension."])
        }
        return groupURL.appendingPathComponent("CaptureInbox", isDirectory: true)
        #endif
    }

    @discardableResult
    static func enqueue(_ item: CaptureItem, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(item.id.uuidString).appendingPathExtension("notesappcapture")
        try JSONEncoder().encode(item).write(to: file, options: .atomic)
        return file
    }

    static func files(in directory: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "notesappcapture" || $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
    }
}
