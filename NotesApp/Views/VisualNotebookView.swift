import SwiftUI

struct VisualNotebookView: View {
    let source: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NotebookTheme.preference) private var theme = NotebookTheme.daylight
    @AppStorage(NotebookLayout.preference) private var layout = NotebookLayout.briefing
    @AppStorage("useGemini") private var useGemini = false
    @State private var export: URL?
    @State private var image: CGImage?
    @State private var drawing: UUID?
    @State private var edition = 0
    @State private var forceNextExport = false
    @State private var status = ""
    private var note: Note { state.notes.first { $0.id == source.id } ?? source }
    private struct Edition: Equatable { let note: Note; let theme: NotebookTheme; let layout: NotebookLayout; let number: Int }

    var body: some View {
        let version = Edition(note: note, theme: theme, layout: layout, number: edition)
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        controls
                        NotebookPaper(note: note, wide: geo.size.width >= 620, theme: theme, layout: layout, illustration: image)
                            .accessibilityIdentifier("notebook-sheet")
                    }.frame(maxWidth: 820).padding(geo.size.width < 430 ? 10 : 18).frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Visual notebook")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }.accessibilityLabel("Close visual notebook")
                }
                ToolbarItem(placement: .primaryAction) {
                    if let export { ShareLink(item: export) { Label("Share PNG", systemImage: "square.and.arrow.up") } }
                }
            }
            .task(id: version) {
                export = nil
                let saved = await Task.detached(priority: .userInitiated) {
                    NotebookIllustration.read(for: version.note.id, revision: IllustrationBrief(version.note).fingerprint)
                }.value
                guard !Task.isCancelled else { return }
                image = saved?.image
                render(version, art: saved)
            }
            .task(id: drawing) {
                guard drawing != nil else { return }
                defer { drawing = nil }
                let starting = note
                guard useGemini, let key = KeychainHelper.geminiKey.nonEmpty else {
                    status = "Add your Gemini API key in Settings → Gemini research briefs, then turn on Use Gemini on this device."
                    return
                }
                do {
                    let model = UserDefaults.standard.string(forKey: "notebookImageModel")?.nonEmpty ?? NotebookIllustration.defaultModel
                    _ = try await NotebookIllustrator.shared.draw(note: starting, key: key, model: model)
                    try Task.checkCancellation()
                    guard IllustrationBrief(starting).fingerprint == IllustrationBrief(note).fingerprint else {
                        status = "The source changed during generation. Generate again for the updated source."
                        return
                    }
                    layout = .briefing
                    status = "Illustration saved on this device."
                    edition += 1
                } catch { if !Task.isCancelled { status = error.localizedDescription } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 805, minHeight: 420, idealHeight: 730)
        #endif
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Picker("Layout", selection: $layout) {
                    ForEach(NotebookLayout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).frame(maxWidth: 300).accessibilityIdentifier("notebook-layout")
                Spacer(minLength: 0)
                Menu {
                    Picker("Color palette", selection: $theme) { ForEach(NotebookTheme.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: { Label(theme.rawValue, systemImage: "paintpalette") }.fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { exportButton; illustrateButton }
                VStack(alignment: .leading, spacing: 6) { exportButton; illustrateButton }
            }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("notebook-status") }
        }
    }

    private var exportButton: some View {
        Button {
            forceNextExport = true
            status = "Generating PNG…"
            edition += 1
        } label: { Label("Generate PNG", systemImage: "photo.badge.plus") }.buttonStyle(.borderedProminent).tint(theme.palette.accent)
            .accessibilityIdentifier("generate-notebook")
    }
    private var illustrateButton: some View {
        Button {
            status = ""
            drawing = UUID()
        } label: {
            if drawing != nil { HStack { ProgressView().controlSize(.small); Text("Illustrating…") } }
            else { Label(image == nil ? "Illustrate with Gemini" : "Redraw with Gemini", systemImage: "wand.and.stars") }
        }.buttonStyle(.bordered).disabled(drawing != nil).accessibilityIdentifier("illustrate-notebook")
    }

    @MainActor private func render(_ version: Edition, art: NotebookIllustration?) {
        let force = forceNextExport
        forceNextExport = false
        do {
            export = try NotebookPaper.export(version.note, theme: version.theme, layout: version.layout, art: art, force: force)
            if force {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { status = "PNG ready to share." }
            }
        } catch { status = error.localizedDescription }
    }
}
