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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var suggestedTags = [String]()
    private var selectedTags: [String] { KnowledgeIndex.tags(tagText.components(separatedBy: ",")) }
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
                        if let url = link {
                            let kind = KnowledgeIndex.category(url)
                            HStack {
                                Label(kind, systemImage: Note.icon(for: kind)).font(.caption.weight(.semibold)).foregroundStyle(Note.tint(for: kind))
                                Spacer()
                                Text(url.host ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                    Section("Why I saved it") { TextField("Optional note", text: $annotation, axis: .vertical).lineLimit(2...5) }
                }
                Section("Tags") {
                    TextField("Separate tags with commas", text: $tagText)
                    #if os(iOS)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    #endif
                    if !suggestedTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(suggestedTags, id: \.self) { tag in
                                    let chosen = selectedTags.contains { KnowledgeIndex.normalize($0) == tag }
                                    Button {
                                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                                            tagText = (chosen ? selectedTags.filter { KnowledgeIndex.normalize($0) != tag } : selectedTags + [tag]).joined(separator: ", ")
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: chosen ? "checkmark" : "plus")
                                            Text(tag)
                                        }.font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 6)
                                            .background(Color.accentColor.opacity(chosen ? 0.20 : 0.08), in: Capsule())
                                    }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                                        .accessibilityLabel((chosen ? "Remove " : "Add ") + tag)
                                }
                            }
                        }
                    }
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
                                try await state.capture(.init(url: personal ? nil : link, text: annotation, tags: selectedTags))
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                            saving = false
                        }
                    }.disabled(saving || (personal ? annotation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : link == nil))
                }
            }
        }.onAppear { tagText = state.captureTags.joined(separator: ", "); focused = true }
        .task(id: state.notes) {
            var counts = [String:Int]()
            for note in state.notes where note.archived != true && note.project == nil {
                for tag in KnowledgeIndex.topics(note) where tag != KnowledgeIndex.normalize(note.category ?? "") { counts[tag, default: 0] += 1 }
            }
            suggestedTags = Array(counts.keys.sorted { counts[$0] == counts[$1] ? $0 < $1 : counts[$0]! > counts[$1]! }.prefix(6))
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 480, minHeight: 290)
        #endif
    }
}
