import Foundation
import CryptoKit

struct LibraryRemote: Equatable {
    let owner: String
    let name: String
    let branch: String
    var key: String { "\(owner.lowercased())/\(name.lowercased())@\(branch)" }

    static var configured: Self {
        let d = UserDefaults.standard
        return Self(owner: d.string(forKey: "githubOwner") ?? "", name: d.string(forKey: "githubRepo") ?? "", branch: d.string(forKey: "githubBranch") ?? "main")
    }
}

struct GitEntry: Decodable, Equatable {
    let path: String
    let type: String
    let sha: String
}

enum GitHubError: LocalizedError {
    case http(Int), invalidResponse, incompleteTree
    var errorDescription: String? {
        switch self {
        case .http(401), .http(403): return "GitHub denied access. Check token permissions and the API rate limit."
        case .http(404): return "GitHub could not find this repository, branch or file. Check Settings."
        case .http(409), .http(422): return "The repository changed during sync. Sync again to reconcile the versions."
        case .http(let code): return "GitHub returned HTTP \(code). Your local notes are saved."
        case .invalidResponse: return "GitHub returned an unreadable response."
        case .incompleteTree: return "GitHub returned an incomplete file listing. Sync stopped before uploading changes."
        }
    }
}

struct GitHubClient {
    static let shared = GitHubClient()
    let session: URLSession
    let authorization: () -> String?

    init(session: URLSession = .shared, authorization: @escaping () -> String? = { GitHubAuth.shared.getAuthHeader() }) {
        self.session = session
        self.authorization = authorization
    }

    func forTransfer() -> Self {
        let header = authorization()
        return Self(session: session, authorization: { header })
    }

    private func request(_ repo: LibraryRemote, path: [String], method: String = "GET", body: [String: Any]? = nil, query: [URLQueryItem] = []) async throws -> Data {
        guard ![repo.owner, repo.name, repo.branch].contains(where: { $0.isEmpty }), !repo.owner.contains("/"), !repo.name.contains("/") else { throw RepositoryError.notConfigured }
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.github.com"
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        components.percentEncodedPath = "/" + (["repos", repo.owner, repo.name] + path).map { $0.addingPercentEncoding(withAllowedCharacters: safe) ?? "" }.joined(separator: "/")
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw RepositoryError.notConfigured }
        var request = URLRequest(url: url)
        if path.starts(with: ["git", "trees"]) {
            // This URL names a moving branch. A cached tree can hide a write from another device.
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }
        request.httpMethod = method
        request.setValue("NotesApp", forHTTPHeaderField: "User-Agent")
        request.setValue(authorization(), forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
        if http.statusCode == 409, path.starts(with: ["git", "trees"]), String(decoding: data, as: UTF8.self).lowercased().contains("empty") {
            return Data(#"{"tree":[],"truncated":false}"#.utf8)
        }
        guard (200..<300).contains(http.statusCode) else { throw GitHubError.http(http.statusCode) }
        return data
    }

    func tree(_ repo: LibraryRemote) async throws -> [GitEntry] {
        struct Tree: Decodable { let tree: [GitEntry]; let truncated: Bool }
        let data = try await request(repo, path: ["git", "trees", repo.branch], query: [.init(name: "recursive", value: "1")])
        let tree = try JSONDecoder().decode(Tree.self, from: data)
        guard !tree.truncated else { throw GitHubError.incompleteTree }
        return tree.tree
    }

    func blob(_ sha: String, in repo: LibraryRemote) async throws -> Data {
        struct Blob: Decodable { let content: String; let encoding: String }
        let data = try await request(repo, path: ["git", "blobs", sha])
        let blob = try JSONDecoder().decode(Blob.self, from: data)
        guard blob.encoding == "base64", let decoded = Data(base64Encoded: blob.content, options: .ignoreUnknownCharacters) else { throw GitHubError.invalidResponse }
        return decoded
    }

    func readFile(_ file: GitEntry, in repo: LibraryRemote) async throws -> Data {
        // Public restores can exceed the unauthenticated API quota in a single library.
        if authorization() == nil {
            let raw = URL(string: "https://raw.githubusercontent.com")!
                .appendingPathComponent(repo.owner).appendingPathComponent(repo.name)
                .appendingPathComponent(repo.branch).appendingPathComponent(file.path)
            let (bytes, response) = try await session.data(from: raw)
            if (response as? HTTPURLResponse)?.statusCode == 200 {
                let gitBlob = Data("blob \(bytes.count)\0".utf8) + bytes
                let sha = Insecure.SHA1.hash(data: gitBlob).map { String(format: "%02x", $0) }.joined()
                if sha == file.sha { return bytes }
            }
        }
        return try await blob(file.sha, in: repo)
    }

    func put(_ text: String, path: String, expectedSHA: String?, message: String, in repo: LibraryRemote) async throws -> String {
        guard authorization() != nil else { throw RepositoryError.readOnly }
        var body: [String: Any] = ["message": message, "branch": repo.branch, "content": Data(text.utf8).base64EncodedString()]
        if let expectedSHA { body["sha"] = expectedSHA }
        let data = try await request(repo, path: ["contents"] + path.split(separator: "/").map(String.init), method: "PUT", body: body)
        struct Written: Decodable { struct Content: Decodable { let sha: String }; let content: Content }
        return try JSONDecoder().decode(Written.self, from: data).content.sha
    }
}
