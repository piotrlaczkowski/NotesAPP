import SwiftUI

struct VisualNotebookView: View {
    let source: Note
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var export: URL?
    @State private var issue: String?
    private var note: Note { state.notes.first { $0.id == source.id } ?? source }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    NotebookPaper(note: note, wide: geo.size.width >= 580)
                        .frame(maxWidth: 760).frame(maxWidth: .infinity)
                        .padding(12)
                    if let issue { Text(issue).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Visual notebook")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if let export {
                        ShareLink(item: export) { Label("Share PNG", systemImage: "square.and.arrow.up") }
                    } else { ProgressView().accessibilityLabel("Preparing notebook image") }
                }
            }
            .task(id: note) {
                export = nil
                do { export = try NotebookPaper.export(note) } catch { issue = error.localizedDescription }
            }
        }
        #if os(macOS)
        .frame(minWidth: 470, idealWidth: 720, minHeight: 450, idealHeight: 720)
        #endif
    }
}
