import SwiftUI
import UniformTypeIdentifiers

struct LibrarySettingsView: View {
    @EnvironmentObject private var state: AppState
    @State private var owner = LibraryRemote.configured.owner
    @State private var repo = LibraryRemote.configured.name
    @State private var branch = LibraryRemote.configured.branch
    @State private var token = ""
    @State private var key = ""
    @State private var hasToken = false
    @State private var hasKey = false
    @State private var model = UserDefaults.standard.string(forKey: "geminiModelName") ?? "gemini-flash-latest"
    @AppStorage("useGemini") private var useGemini = false
    @AppStorage("autoSyncEnabled") private var automatic = true
    #if os(macOS)
    @AppStorage(GitHubAuth.cliPreference) private var useCLI = false
    #endif
    @AppStorage("showVisualNotebooks") private var notebooks = true
    @AppStorage("notebooksForAllSources") private var allNotebooks = false
    @State private var message = ""
    @State private var importing = false
    @State private var preparing = false
    @State private var notebookStatus = ""
    @AppStorage(NotebookTheme.preference) private var notebookTheme = NotebookTheme.daylight
    @AppStorage(NotebookLayout.preference) private var notebookLayout = NotebookLayout.briefing
    @AppStorage("notebookImageModel") private var imageModel = NotebookIllustration.defaultModel

    var body: some View {
        NavigationStack {
            Form {
                Section("GitHub library") {
                    TextField("Owner", text: $owner)
                    TextField("Repository", text: $repo)
                    TextField("Branch", text: $branch)
                    #if os(macOS)
                    Toggle("Use this Mac’s GitHub CLI login", isOn: $useCLI)
                        .onChange(of: useCLI) { _, _ in token = "" }
                    if useCLI {
                        Text("Sync uses the active github.com account from gh on this Mac.").font(.caption).foregroundStyle(.secondary)
                    } else { tokenFields }
                    #else
                    tokenFields
                    #endif
                    Toggle("Sync automatically", isOn: $automatic)
                    Button("Save and sync") {
                        let values = [owner, repo, branch].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        guard !values.contains(""), !values[0].contains("/"), !values[1].contains("/") else { message = "Enter an owner, repository name, and branch."; return }
                        if !token.isEmpty {
                            guard GitHubAuth.shared.savePAT(token.trimmingCharacters(in: .whitespacesAndNewlines)) else { message = "Keychain could not save the GitHub token."; return }
                            token = ""; hasToken = true
                        }
                        let d = UserDefaults.standard
                        for (k, v) in zip(["githubOwner", "githubRepo", "githubBranch"], values) { d.set(v, forKey: k) }
                        message = ""
                        Task { await state.sync() }
                    }.disabled(state.syncInProgress)
                    if state.syncInProgress { ProgressView("Syncing…") }
                    if let status = state.syncMessage { Text(status).font(.caption) }
                    let pending = state.notes.filter { $0.syncStatus != .synced }.count
                    if pending > 0 { Label("\(pending) awaiting backup or review", systemImage: "icloud.and.arrow.up").font(.caption) }
                }
                Section("Gemini research briefs") {
                    Toggle("Use Gemini on this device", isOn: $useGemini)
                    if useGemini {
                        SecureField(hasKey ? "Replace Gemini API key" : "Gemini API key", text: $key)
                        TextField("Model", text: $model)
                        Text("Gemini receives the saved source text to extract its contribution, takeaways and research value.").font(.caption).foregroundStyle(.secondary)
                        Button("Save Gemini settings") {
                            let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !typed.isEmpty || UserDefaults.standard.string(forKey: "geminiApiKey")?.nonEmpty != nil {
                                let value = typed.nonEmpty ?? KeychainHelper.geminiKey
                                guard !value.isEmpty, KeychainHelper.setGeminiKey(value) else { message = "Keychain could not save the Gemini key."; return }
                                key = ""; hasKey = true
                            }
                            guard hasKey else { message = "Enter a Gemini API key."; return }
                            let name = model.trimmingCharacters(in: .whitespacesAndNewlines)
                            UserDefaults.standard.set(name.nonEmpty ?? "gemini-flash-latest", forKey: "geminiModelName")
                            LLMManager.shared.refreshGeminiConfig()
                            message = "Gemini settings saved."
                            Task { await state.enrichPending() }
                        }
                    }
                    if let url = wikiURL { Link("Open repository wiki", destination: url) }
                    Text("Repository enrichment uses the GEMINI_API_KEY Actions secret.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Visual notebooks") {
                    Toggle("Show visual notebooks", isOn: $notebooks)
                    if notebooks {
                        Picker("Show for", selection: $allNotebooks) { Text("Research papers").tag(false); Text("All sources").tag(true) }
                        Picker("Color palette", selection: $notebookTheme) { ForEach(NotebookTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        Picker("Layout", selection: $notebookLayout) { ForEach(NotebookLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                        if useGemini { TextField("Gemini image model", text: $imageModel) }
                        Button(preparing ? "Preparing notebooks…" : "Prepare offline notebooks") { prepareNotebooks() }.disabled(preparing)
                        #if os(macOS)
                        Button("Show saved notebook images") {
                            do {
                                try FileManager.default.createDirectory(at: NotebookPaper.directory, withIntermediateDirectories: true)
                                NSWorkspace.shared.open(NotebookPaper.directory)
                            } catch { notebookStatus = error.localizedDescription }
                        }
                        #endif
                        if !notebookStatus.isEmpty { Text(notebookStatus).font(.caption).foregroundStyle(.secondary) }
                        Text("Generate PNG works offline. Illustrate with Gemini sends the saved brief to your image model when you request a drawing. The illustration is saved on this device.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("Library recovery") {
                    Button("Import a notes.json backup") { importing = true }
                    Text("Add missing notes from an earlier installation or backup.").font(.caption).foregroundStyle(.secondary)
                }
                if !message.isEmpty { Text(message).font(.callout) }
                Section { NavigationLink("Appearance, local models and advanced settings") { SettingsView() } }
            }.formStyle(.grouped).navigationTitle("Settings")
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                Task {
                    do {
                        let url = try result.get()
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let data = try Data(contentsOf: url)
                        let count = try await NoteRepository.shared.importLibrary(data)
                        await state.reload()
                        message = "Restored \(count) missing notes."
                    } catch { message = error.localizedDescription }
                }
            }
            .onAppear { hasToken = GitHubAuth.shared.getPAT()?.nonEmpty != nil; hasKey = !KeychainHelper.geminiKey.isEmpty }
            .onChange(of: useGemini) { _, _ in LLMManager.shared.refreshGeminiConfig() }
            #if os(iOS)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            #endif
        }
    }

    @ViewBuilder private var tokenFields: some View {
        SecureField(hasToken ? "Replace GitHub token" : "GitHub token", text: $token)
        Text("A token with Contents read and write access backs up your captures. Public repositories can also be read without a token.").font(.caption).foregroundStyle(.secondary)
    }

    private func prepareNotebooks() {
        let sources = state.notes.filter { $0.archived != true && SourceNotebook.enabled(for: $0, show: notebooks, allSources: allNotebooks) }
        preparing = true
        Task { @MainActor in
            defer { preparing = false }
            do {
                for (i, source) in sources.enumerated() {
                    notebookStatus = "Preparing \(i + 1) of \(sources.count)…"
                    try autoreleasepool { _ = try NotebookPaper.export(source) }
                    await Task.yield()
                }
                notebookStatus = "\(sources.count) notebooks available offline."
            } catch { notebookStatus = error.localizedDescription }
        }
    }

    private var wikiURL: URL? {
        let remote = LibraryRemote.configured
        guard !remote.owner.isEmpty, !remote.name.isEmpty else { return nil }
        return URL(string: "https://github.com")?.appendingPathComponent(remote.owner).appendingPathComponent(remote.name).appendingPathComponent("blob").appendingPathComponent(remote.branch).appendingPathComponent("wiki/library/index.md")
    }
}
