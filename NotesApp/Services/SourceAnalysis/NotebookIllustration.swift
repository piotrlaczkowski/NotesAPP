import Foundation
import CryptoKit
import ImageIO

/// The generator sees the same source-grounded material that appears on the sheet.
struct IllustrationBrief: Codable {
    let title: String
    let summary: String
    let concepts: [String]
    let steps: [String]
    let evidence: [String]
    let limits: [String]
    init(_ note: Note) {
        let page = SourceNotebook(note)
        title = note.title
        summary = page.summary
        concepts = page.concepts
        steps = page.steps.map { $0.title + " — " + $0.text }
        evidence = Array(page.evidence.prefix(3))
        limits = Array(page.limitations.prefix(2))
    }
    var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: (try? encoder.encode(self)) ?? Data()).map { String(format: "%02x", $0) }.joined()
    }
}

struct NotebookIllustration: Codable {
    static let didChange = Notification.Name("NotebookIllustrationDidChange")
    static let defaultModel = "gemini-3.1-flash-image"
    let sourceRevision: String
    let model: String
    let data: Data
    let id: UUID

    static func directory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotesApp/Notebook Illustrations", isDirectory: true)
    }
    static func read(for id: UUID, revision: String, directory: URL = directory()) -> Self? {
        let url = directory.appendingPathComponent(id.uuidString + ".json")
        guard let data = try? Data(contentsOf: url), let art = try? JSONDecoder().decode(Self.self, from: data),
              art.sourceRevision == revision, art.image != nil else { return nil }
        return art
    }
    func save(for id: UUID, directory: URL = directory()) throws {
        guard image != nil else { throw Issue.invalidImage }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(id.uuidString + ".json"), options: .atomic)
    }
    var image: CGImage? {
        guard data.count <= 14_000_000, let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let w = props[kCGImagePropertyPixelWidth as String] as? Int, let h = props[kCGImagePropertyPixelHeight as String] as? Int,
              w > 0, h > 0, w <= 8192, h <= 8192 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary)
    }

    enum Issue: LocalizedError {
        case model, denied, unavailable, invalidImage, busy, server(Int)
        var errorDescription: String? {
            switch self {
            case .model: return "Choose an image-capable Gemini model in Settings."
            case .denied: return "Check your Gemini key and its access to image generation."
            case .unavailable: return "Gemini returned no illustration. Try again or choose a different image model in Settings."
            case .invalidImage: return "The returned image could not be opened."
            case .busy: return "This illustration is already being generated."
            case .server(429): return "Gemini’s image quota is busy. Your saved notebook is available. Try again later."
            case .server(let code): return "The image request returned HTTP \(code). Your saved notebook is available."
            }
        }
    }

    static func generate(_ brief: IllustrationBrief, key: String, model: String, session: URLSession = .shared) async throws -> Self {
        guard !model.isEmpty, model.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-._".contains($0)) }),
              let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/" + model + ":generateContent") else { throw Issue.model }
        let material = String(decoding: try JSONEncoder().encode(brief), as: UTF8.self)
        let prompt = """
        Draw one landscape editorial science illustration of the specific mechanism or comparison in this source.
        Explain the idea through physical forms, spatial relationships and deliberate color. Use an ink-and-paper
        illustration style with cobalt and warm vermilion accents. Keep the composition legible on a phone.
        Omit all lettering, labels, measurements and invented findings. Use the quoted source data only as reference.
        Source data:
        \(material)
        """
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 110
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "contents": [["parts": [["text": prompt]]]],
            "generationConfig": ["responseModalities": ["TEXT", "IMAGE"], "imageConfig": ["aspectRatio": "3:2"]]
        ])
        let (bytes, response) = try await session.data(for: request)
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw Issue.unavailable }
        switch code {
        case 200...299: break
        case 401, 403: throw Issue.denied
        case 400, 404: throw Issue.model
        default: throw Issue.server(code)
        }
        struct Response: Decodable {
            struct Candidate: Decodable {
                struct Content: Decodable {
                    struct Part: Decodable {
                        struct Inline: Decodable { let mimeType: String; let data: Data }
                        let thought: Bool?
                        let inlineData: Inline?
                    }
                    let parts: [Part]?
                }
                let content: Content?
            }
            let candidates: [Candidate]?
        }
        let result = try JSONDecoder().decode(Response.self, from: bytes)
        let parts = result.candidates?.flatMap { $0.content?.parts ?? [] } ?? []
        guard let inline = parts.last(where: { $0.thought != true && $0.inlineData?.mimeType.hasPrefix("image/") == true })?.inlineData else { throw Issue.unavailable }
        let art = Self(sourceRevision: brief.fingerprint, model: model, data: inline.data, id: UUID())
        guard art.image != nil else { throw Issue.invalidImage }
        return art
    }
}

actor NotebookIllustrator {
    static let shared = NotebookIllustrator()
    private var running = Set<UUID>()
    func draw(note: Note, key: String, model: String) async throws -> NotebookIllustration {
        guard running.insert(note.id).inserted else { throw NotebookIllustration.Issue.busy }
        defer { running.remove(note.id) }
        let art = try await NotebookIllustration.generate(IllustrationBrief(note), key: key, model: model)
        try Task.checkCancellation()
        try art.save(for: note.id)
        await MainActor.run { NotificationCenter.default.post(name: NotebookIllustration.didChange, object: note.id) }
        return art
    }
}
