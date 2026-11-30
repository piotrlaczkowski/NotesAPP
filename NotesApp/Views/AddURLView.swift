import SwiftUI

struct AddURLView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var personal = false
    @State private var text = ""
    @State private var annotation = ""
    @State private var tagText = ""
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool
    private var link: URL? { CaptureItem.webURL(text) }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Capture", selection: $personal) { Text("Web link").tag(false); Text("Personal note").tag(true) }.pickerStyle(.segmented)
                if personal {
                    Section("Note") { TextEditor(text: $annotation).frame(minHeight: 110).focused($focused) }
                } else {
                    Section("Source link") {
                        TextField("https://…", text: $text)
                            #if os(iOS)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                            #endif
                            .focused($focused)
                    }
                    Section("Why I saved it") { TextField("Optional note", text: $annotation, axis: .vertical).lineLimit(2...5) }
                }
                Section("Tags") {
                    TextField("Separate tags with commas", text: $tagText)
                    #if os(iOS)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    #endif
                }
                if let error { Text(error).foregroundStyle(.red) }
            }.formStyle(.grouped)
            .navigationTitle("Capture a source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saving = true
                        Task {
                            do {
                                try await state.capture(.init(url: personal ? nil : link, text: annotation, tags: KnowledgeIndex.tags(tagText.components(separatedBy: ","))))
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(saving || (personal ? annotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : link == nil))
                }
            }
        }.onAppear { tagText = state.captureTags.joined(separator: ", "); focused = true }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 290)
        #endif
    }
}
