import Foundation

class GitHubAuth {
    static let shared = GitHubAuth()
    
    private let keychain = KeychainHelper.self
    
    enum AuthMethod {
        case pat
        case oauth
        case ssh
    }
    
    var currentMethod: AuthMethod {
        if keychain.get(forKey: "github_pat") != nil {
            return .pat
        } else if keychain.get(forKey: "github_oauth_token") != nil {
            return .oauth
        } else if keychain.get(forKey: "github_ssh_key") != nil {
            return .ssh
        }
        return .pat
    }
    
    func savePAT(_ token: String) -> Bool {
        return keychain.save(token, forKey: "github_pat")
    }
    
    func getPAT() -> String? {
        return keychain.get(forKey: "github_pat")
    }
    
    func saveOAuthToken(_ token: String) -> Bool {
        return keychain.save(token, forKey: "github_oauth_token")
    }
    
    func getOAuthToken() -> String? {
        return keychain.get(forKey: "github_oauth_token")
    }
    
    func saveSSHKey(_ key: String) -> Bool {
        return keychain.save(key, forKey: "github_ssh_key")
    }
    
    func getSSHKey() -> String? {
        return keychain.get(forKey: "github_ssh_key")
    }
    
    func getAuthHeader() -> String? {
        #if os(macOS)
        if UserDefaults.standard.bool(forKey: Self.cliPreference) {
            return commandLineToken().map { "Bearer " + $0 }
        }
        #endif
        if let token = getPAT()?.nonEmpty ?? getOAuthToken()?.nonEmpty { return "Bearer " + token }
        return nil
    }

    #if os(macOS)
    static let cliPreference = "useGitHubCLI"

    // GUI launches have a minimal PATH. Ask the chosen local GitHub CLI for its active
    // github.com login once per sync, keeping the response in memory for that transfer.
    private func commandLineToken() -> String? {
        let locations = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh"]
        guard let path = locations.first(where: FileManager.default.isExecutableFile(atPath:)) else { return nil }
        let process = Process()
        let output = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = ["auth", "token", "--hostname", "github.com"]
        process.environment = ProcessInfo.processInfo.environment.merging(["GH_PROMPT_DISABLED": "1"]) { _, value in value }
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = output
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        guard finished.wait(timeout: .now() + 3) == .success else {
            if process.isRunning { process.terminate() }
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let token = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return token.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }
    #endif
    
    func hasAuthentication() -> Bool {
        return getAuthHeader() != nil
    }
}

