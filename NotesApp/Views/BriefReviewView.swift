import SwiftUI

struct BriefReviewView: View {
    let source: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = Phase.working("Reading source…")
    @State private var baseline: Note?
    @State private var proposed: Note?
    @State private var origin = ""
    @State private var showCurrent = false
    @State private var settings = false
    @State private var attempt = 0
    @State private var saving = false
    private enum Phase: Equatable { case working(String), needsKey, ready, failed(String) }

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .working(let label):
                    ProgressView(label).frame(maxWidth: .infinity, maxHeight: .infinity)
                case .needsKey:
                    ContentUnavailableView {
                        Label("Connect Gemini", systemImage: "sparkles")
                    } description: {
                        Text("Enable Gemini and save your API key to review this source on this device.")
                    } actions: {
                        Button("Open Gemini settings") { settings = true }.buttonStyle(.borderedProminent)
                    }
                case .failed(let reason):
                    ContentUnavailableView {
                        Label("Review unavailable", systemImage: "doc.text.magnifyingglass")
                    } description: { Text(reason) } actions: {
                        Button("Try again") { attempt += 1 }.buttonStyle(.bordered)
                    }
                case .ready:
                    if let proposed, let baseline {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                Picker("Brief version", selection: $showCurrent) {
                                    Text("Suggested").tag(false)
                                    Text("Current").tag(true)
                                }.pickerStyle(.segmented)
                                Text(origin).font(.caption).foregroundStyle(.secondary)
                                fields(showCurrent ? baseline : proposed)
                            }.padding(20).frame(maxWidth: 700, alignment: .leading).frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showCurrent)
            .navigationTitle("Review AI brief")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if phase == .ready, let proposed {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply brief") {
                            saving = true
                            Task {
                                defer { saving = false }
                                do {
                                    try await NoteRepository.shared.save(proposed)
                                    await state.reload()
                                    Task { await state.autoSync(force: true) }
                                    dismiss()
                                } catch { phase = .failed(error.localizedDescription) }
                            }
                        }.disabled(saving)
                    }
                }
            }
            .task(id: attempt) { await evaluate() }
            .sheet(isPresented: $settings, onDismiss: { attempt += 1 }) {
                VStack(alignment: .trailing, spacing: 0) {
                    Button("Done") { settings = false }.padding()
                    LibrarySettingsView()
                }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 450)
                #endif
            }
        }
        #if os(macOS)
        .frame(minWidth: 470, idealWidth: 620, minHeight: 420, idealHeight: 610)
        #endif
    }

    @ViewBuilder private func fields(_ note: Note) -> some View {
        let wiki = note.displayedWikiBrief
        Text(note.title).font(.system(.title2, design: .serif).weight(.medium)).textSelection(.enabled)
        field("Summary", wiki?.summary.nonEmpty ?? note.summary)
        field("Main contribution", wiki?.contribution.nonEmpty ?? note.whatIsIt ?? "")
        field("Why keep it", wiki?.whyKeep.nonEmpty ?? note.whyAdvantageous ?? "")
        let guide = note.assessment?.guide ?? wiki?.guide
        field("Problem", guide?.problem ?? "")
        field("Approach", guide?.method ?? "")
        field("Added value", guide?.addedValue ?? "")
        field("Try next", bullets(guide?.nextSteps ?? []))
        field("Open questions", bullets(guide?.openQuestions ?? []))
        field("Evidence", bullets(note.assessment?.evidence ?? wiki?.evidence ?? []))
        field("Limitations", bullets(note.assessment?.limitations ?? wiki?.limitations ?? []))
        field("Takeaways", bullets(wiki?.insights ?? note.keyInsights))
        field("Applications", note.potentialApplications)
        field("Impact", note.impactStatement)
        field("Tags", note.tags.joined(separator: " · "))
        if !note.content.isEmpty {
            DisclosureGroup("Source text") { Text(note.content).font(.callout).textSelection(.enabled) }
        }
    }

    @ViewBuilder private func field(_ heading: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 5) { Text(heading).font(.headline); Text(text).textSelection(.enabled) }
        }
    }

    private func bullets(_ values: [String]) -> String { values.map { "•  " + $0 }.joined(separator: "\n") }

    @MainActor private func evaluate() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "useGemini"), let key = KeychainHelper.geminiKey.nonEmpty else { phase = .needsKey; return }
        guard let current = await NoteRepository.shared.fetch(id: source.id), current.syncStatus != .conflict else {
            phase = .failed("Resolve the source’s sync conflict before reviewing its brief.")
            return
        }
        baseline = current
        proposed = nil
        showCurrent = false
        phase = .working("Reading source…")
        var text = current.content
        var metadata: ContentMetadata?
        var input = "Saved note"
        do {
            if let url = current.url {
                do {
                    let result = try await URLContentExtractor.shared.extractForReview(url)
                    guard let fresh = result.content.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty else { throw ContentExtractionError.invalidData }
                    text = String(fresh.prefix(180_000))
                    metadata = result.metadata
                    input = result.fullTextPDF ? "Fresh PDF text" : "Freshly read source"
                } catch {
                    try Task.checkCancellation()
                    guard !text.isEmpty else { throw error }
                    input = "Saved source text · original unavailable"
                }
            }
            try Task.checkCancellation()
            guard !text.isEmpty else { throw LLMError(message: "This source has no readable text to evaluate.") }
            phase = .working("Evaluating evidence with Gemini…")
            let model = defaults.string(forKey: "geminiModelName")?.nonEmpty ?? "gemini-flash-latest"
            let gemini = IntegratedGeminiService(apiKey: key, modelName: model)
            let prompt = [current.title, current.url?.absoluteString ?? "", text].joined(separator: "\n")
            let analysis = try await gemini.analyzeContent(content: prompt, metadata: metadata, characterLimit: 120_000)
            try Task.checkCancellation()
            guard !analysis.summary.isEmpty else { throw LLMError(message: "Gemini returned an empty summary.") }
            proposed = current.evaluated(with: analysis, text: text, model: model)
            origin = input + " · " + model
            phase = .ready
        } catch {
            if !Task.isCancelled { phase = .failed(error.localizedDescription) }
        }
    }
}
