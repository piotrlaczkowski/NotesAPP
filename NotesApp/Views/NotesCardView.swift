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
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    private var smallScreen: Bool { sizeClass == .compact }
    #else
    private var smallScreen: Bool { false }
    #endif
    private var repository: String? {
        guard note.url?.host?.lowercased() == "github.com", let path = note.url?.pathComponents.dropFirst(), path.count == 2 else { return nil }
        return path.joined(separator: "/")
    }
    private var displayTitle: String {
        guard let repository else { return note.title }
        let raw = note.title.replacingOccurrences(of: #"^GitHub\s*[-–—]\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let colon = raw.firstIndex(of: ":"), raw[..<colon].lowercased() == repository.lowercased() {
            return String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? repository
        }
        return raw
    }
    private var subtitle: String? {
        if let excerpt = hit.snippet { return excerpt }
        let brief = note.displayedWikiBrief
        let title = KnowledgeIndex.normalize(displayTitle)
        let candidates: [String?] = [note.assessment?.guide?.addedValue, brief?.contribution, note.whatIsIt, note.annotation,
                                     note.whyAdvantageous, brief?.summary, note.summary]
        for case let text? in candidates {
            let comparison = KnowledgeIndex.normalize(text)
            guard !comparison.isEmpty else { continue }
            let prefix = String(title.prefix(44))
            if comparison == title || (prefix.count >= 22 && comparison.hasPrefix(prefix)) { continue }
            return text
        }
        return nil
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) { mainButton; pinButton }
            Spacer(minLength: 0)
            tagStrip
            notebookFooter
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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
                        Text(repository ?? note.url?.host?.replacingOccurrences(of: "www.", with: "") ?? "Local note")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if let thumb, !smallScreen {
                        Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 68, height: 43).clipped().clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                }.frame(minHeight: 43).padding(.trailing, 26).foregroundStyle(color)
                if let thumb, smallScreen {
                    Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill)
                        .frame(maxWidth: .infinity).frame(height: 86).clipped().clipShape(RoundedRectangle(cornerRadius: 9))
                }
                MatchedText(value: displayTitle, terms: terms).font(.title3.weight(.semibold))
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
    private var tagStrip: some View {
        HStack(spacing: 5) {
            ForEach(topics, id: \.self) { tag in
                Button { onTag(tag) } label: {
                    Text("#" + tag).font(.caption2.weight(.semibold)).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 4)
                        .background(color.opacity(selectedTags.contains(tag) ? 0.26 : 0.10), in: Capsule())
                }.buttonStyle(.plain).foregroundStyle(color).accessibilityLabel("Filter by " + tag)
            }
            Spacer(minLength: 2)
            Text(note.dateCreated, format: .dateTime.month(.abbreviated).day()).font(.caption2).foregroundStyle(.secondary).fixedSize()
            if note.syncStatus != .synced { Image(systemName: note.syncStatus == .conflict ? "exclamationmark.triangle" : "icloud.and.arrow.up").font(.caption).foregroundStyle(.secondary) }
        }.padding(.horizontal, 15).padding(.bottom, 10)
    }
    @ViewBuilder private var notebookFooter: some View {
        if let onNotebook {
            Button(action: onNotebook) {
                HStack(spacing: 7) {
                    Image(systemName: "square.3.layers.3d")
                    Text("Visual notebook").font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption2.bold())
                }.foregroundStyle(thumb == nil ? color : theme.palette.coverInk)
                    .padding(.horizontal, 15).padding(.vertical, 9).frame(maxWidth: .infinity)
                    .background(thumb == nil ? color.opacity(0.09) : theme.palette.cover)
                    .overlay(alignment: .top) { Rectangle().fill(color.opacity(0.16)).frame(height: 1) }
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
