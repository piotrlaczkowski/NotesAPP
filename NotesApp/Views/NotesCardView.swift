import SwiftUI

struct MatchedText: View {
    let value: String
    let terms: [String]
    var body: some View {
        var attributed = AttributedString(value)
        for term in terms where !term.isEmpty {
            var start = value.startIndex
            while start < value.endIndex, let range = value.range(of: term, options: [.caseInsensitive,.diacriticInsensitive], range: start..<value.endIndex) {
                if let a = AttributedString.Index(range.lowerBound, within: attributed), let b = AttributedString.Index(range.upperBound, within: attributed) {
                    attributed[a..<b].inlinePresentationIntent = .stronglyEmphasized
                    attributed[a..<b].backgroundColor = Color.accentColor.opacity(0.20)
                }
                start = range.upperBound
            }
        }
        return Text(attributed)
    }
}

struct NotesCardView: View {
    let hit: LibrarySearch.Hit
    let terms: [String]
    let selectedTags: Set<String>
    let onTag: (String) -> Void
    let onTap: () -> Void
    let onPin: () -> Void
    let onNotebook: (() -> Void)?
    @AppStorage(NotebookTheme.preference) private var theme = NotebookTheme.daylight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var thumb: CGImage?
    private var note: Note { hit.note }

    @State private var artRevision = 0
    private var color: Color { note.sourceTint }
    private var topics: [String] {
        Array(KnowledgeIndex.topics(note).filter { $0 != KnowledgeIndex.normalize(note.category ?? "") }.prefix(2))
    }
    private var subtitle: String? {
        let brief = note.displayedWikiBrief
        let candidates: [String?] = [hit.snippet, note.assessment?.guide?.addedValue, brief?.contribution, note.whatIsIt, brief?.summary, note.summary, note.annotation]
        return candidates.compactMap { $0?.nonEmpty }.first
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) { mainButton; pinButton }
            tagStrip
            notebookFooter
        }.frame(maxWidth: .infinity, alignment: .leading)
            .background { shape.fill(.background); shape.fill(LinearGradient(colors: [color.opacity(hovering ? 0.14 : 0.08), .clear], startPoint: .topLeading, endPoint: .bottomTrailing)) }
            .clipShape(shape).overlay { shape.strokeBorder(color.opacity(hovering ? 0.55 : 0.24)) }
            .shadow(color: color.opacity(hovering ? 0.14 : 0.05), radius: hovering ? 8 : 3, y: hovering ? 3 : 1)
            .offset(y: hovering && !reduceMotion ? -2 : 0).onHover { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
            .sensoryFeedback(.selection, trigger: note.isPinned == true)
            .onReceive(NotificationCenter.default.publisher(for: NotebookIllustration.didChange)) { change in
                if change.object as? UUID == note.id { artRevision += 1 }
            }
            .task(id: ArtInput(note: note, visible: onNotebook != nil, revision: artRevision)) { await loadThumbnail() }
    }

    private var mainButton: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    Image(systemName: note.sourceIcon).font(.body.weight(.medium)).frame(width: 33, height: 33)
                        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.category ?? "Source").font(.caption.weight(.bold)).foregroundStyle(color)
                        Text(note.url?.host?.replacingOccurrences(of: "www.", with: "") ?? note.dateCreated.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.padding(.trailing, 33).foregroundStyle(color)
                if let thumb { Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill).frame(maxWidth: .infinity).frame(height: 86).clipped().clipShape(RoundedRectangle(cornerRadius: 9)) }
                MatchedText(value: note.title, terms: terms).font(.title3.weight(.semibold))
                    .foregroundStyle(.primary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    VStack(alignment: .leading, spacing: 3) {
                        if let field = hit.field { Text("Match in " + field.lowercased()).font(.caption2.bold()).foregroundStyle(color) }
                        MatchedText(value: subtitle, terms: terms).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(15)
                .multilineTextAlignment(.leading).contentShape(Rectangle())
        }.buttonStyle(CardButtonStyle()).accessibilityIdentifier("source-" + note.id.uuidString)
            .accessibilityLabel([note.title, note.category, hit.field, hit.snippet].compactMap { $0 }.joined(separator: ", "))
    }
    private var pinButton: some View {
        Button(action: onPin) {
            Image(systemName: note.isPinned == true ? "pin.fill" : "pin").font(.subheadline.weight(.semibold))
                .foregroundStyle(note.isPinned == true ? color : .secondary).frame(width: 40, height: 40)
                .contentShape(Rectangle()).symbolEffect(.bounce, options: .nonRepeating, value: !reduceMotion && note.isPinned == true)
        }.buttonStyle(.plain).padding(5).accessibilityLabel((note.isPinned == true ? "Unpin " : "Pin ") + note.title)
    }
    @ViewBuilder private var tagStrip: some View {
        if !topics.isEmpty {
            HStack(spacing: 5) {
                ForEach(topics, id: \.self) { tag in
                    Button { onTag(tag) } label: {
                        Text("#" + tag).font(.caption2.weight(.semibold)).lineLimit(1).padding(.horizontal, 8).padding(.vertical, 5)
                            .background(color.opacity(selectedTags.contains(tag) ? 0.26 : 0.10), in: Capsule())
                    }.buttonStyle(.plain).foregroundStyle(color).accessibilityLabel("Filter by " + tag)
                }
                Spacer(minLength: 0)
                if note.syncStatus != .synced { Image(systemName: note.syncStatus == .conflict ? "exclamationmark.triangle" : "icloud.and.arrow.up").font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal, 15).padding(.bottom, 12)
        }
    }
    @ViewBuilder private var notebookFooter: some View {
        if let onNotebook {
            Button(action: onNotebook) {
                HStack(spacing: 8) {
                    Image(systemName: "square.3.layers.3d").foregroundStyle(theme.palette.signal)
                    Text("Visual notebook").font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }.foregroundStyle(theme.palette.coverInk).padding(.horizontal, 15).padding(.vertical, 9)
                    .frame(maxWidth: .infinity).background(theme.palette.cover)
            }.buttonStyle(.plain)
        }
    }
    @MainActor private func loadThumbnail() async {
        let item = note
        guard onNotebook != nil else { thumb = nil; return }
        let loaded = await Task.detached(priority: .utility) { () -> CGImage? in
            let file = NotebookIllustration.directory().appendingPathComponent(item.id.uuidString + ".json")
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            return NotebookIllustration.read(for: item.id, revision: IllustrationBrief(item).fingerprint)?.image
        }.value
        if !Task.isCancelled { thumb = loaded }
    }
    private struct ArtInput: Equatable { let note: Note; let visible: Bool; let revision: Int }
}

struct CardButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.987 : 1)
            .opacity(configuration.isPressed ? 0.90 : 1)
            .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.12), value: configuration.isPressed)
    }
}

extension Note {
    var sourceTint: Color { Self.tint(for: category) }
    static func tint(for category: String?) -> Color {
        switch category?.lowercased() {
        case "research paper": return .light(Color(hex: "70469C"), dark: Color(hex: "D5AEF4"))
        case "code repository": return .light(Color(hex: "1A6483"), dark: Color(hex: "86D1E9"))
        case "article", "book": return .light(Color(hex: "91502D"), dark: Color(hex: "ECB28C"))
        case "tutorial", "documentation": return .light(Color(hex: "336D54"), dark: Color(hex: "96D9B6"))
        case "research brief", "personal note": return .light(Color(hex: "80601C"), dark: Color(hex: "E5C479"))
        case "news", "post", "video", "podcast": return .light(Color(hex: "984B66"), dark: Color(hex: "F3AAC0"))
        default: return .secondary
        }
    }
}
