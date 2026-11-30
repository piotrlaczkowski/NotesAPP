import SwiftUI

@main
struct NotesApp: App {
    @StateObject private var state = AppState()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .preferredColorScheme(state.colorScheme)
                .task {
                    await state.resume()
                }
                .onChange(of: phase) { _, now in
                    if now == .active { Task { await state.resume() } }
                }
                .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
                    if phase == .active { Task { await state.resume() } }
                }
                .onOpenURL { url in
                    if url.scheme == "notesapp", url.host == "graph" || url.host == "source" {
                        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                        state.graphTopic = query.first(where: { $0.name == "topic" })?.value.map(KnowledgeIndex.normalize) ?? ""
                        let raw = query.first(where: { $0.name == "source" })?.value ?? url.lastPathComponent
                        state.graphSource = UUID(uuidString: raw)
                        state.section = .topics
                        return
                    }
                    #if os(macOS)
                    if url.isFileURL, url.pathExtension == "notesappcapture" {
                        Task {
                            do {
                                let item = try JSONDecoder().decode(CaptureItem.self, from: Data(contentsOf: url))
                                try await state.capture(item)
                                if url.deletingLastPathComponent().resolvingSymlinksInPath().path == (try CaptureInbox.sharedDirectory()).resolvingSymlinksInPath().path,
                                   url.deletingPathExtension().lastPathComponent == item.id.uuidString {
                                    try? FileManager.default.removeItem(at: url)
                                }
                            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                                await state.reload() // The foreground inbox drain already imported this capture.
                            } catch { state.storageIssue = error.localizedDescription }
                        }
                        return
                    }
                    #endif
                    guard url.scheme == "notesapp", ["open", "process", "capture"].contains(url.host ?? "") else { return }
                    Task {
                        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                        if let text = query.first(where: { $0.name == "url" })?.value, let link = CaptureItem.webURL(text) {
                            do { try await state.capture(.init(url: link)) }
                            catch { state.storageIssue = error.localizedDescription }
                        } else { await state.resume() }
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 1060, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Capture a source") { state.openCapture() }.keyboardShortcut("n")
            }
            CommandMenu("Library") {
                Button("Find in library") { state.section = .library; state.searching = true }.keyboardShortcut("f")
                Button("Topic graph") { state.section = .topics }.keyboardShortcut("2")
                Button("Research sources") { state.section = .research }.keyboardShortcut("3")
            }
        }
        #endif
    }
}
