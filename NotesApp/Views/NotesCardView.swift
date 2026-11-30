import SwiftUI

struct NotesCardView: View {
    let note: Note
    let onTap: () -> Void
    let onPin: () -> Void
    let onNotebook: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let color = note.sourceTint
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let category = KnowledgeIndex.normalize(note.category ?? "")
        let topics = Array(KnowledgeIndex.topics(note).filter { $0 != category }.prefix(2))
        VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topTrailing) {
            Button(action: onTap) {
                VStack(alignment: .leading, spacing: 10) {
                    Label(note.category ?? "Source", systemImage: note.sourceIcon)
                        .font(.caption.weight(.semibold)).foregroundStyle(color)
                        .padding(.trailing, 32)
                    Text(note.title)
                        .font(.system(.title3, design: .serif).weight(.semibold))
                        .foregroundStyle(.primary).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    if let summary = note.displayedWikiBrief?.summary.nonEmpty ?? note.summary.nonEmpty ?? note.annotation?.nonEmpty {
                        Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if !topics.isEmpty {
                        HStack(spacing: 5) {
                            ForEach(topics, id: \.self) { tag in
                                Text("#" + tag).font(.caption2.weight(.medium)).lineLimit(1)
                                    .padding(.horizontal, 7).padding(.vertical, 3)
                                    .background(color.opacity(0.09), in: Capsule())
                            }
                        }.foregroundStyle(color)
                    }
                    HStack(spacing: 6) {
                        if let host = note.url?.host { Text(host.replacingOccurrences(of: "www.", with: "")).lineLimit(1); Text("·") }
                        Text(note.dateCreated, format: .dateTime.month(.abbreviated).day().year())
                        Spacer(minLength: 3)
                        if note.syncStatus != .synced {
                            Image(systemName: note.syncStatus == .conflict ? "exclamationmark.triangle" : "icloud.and.arrow.up")
                                .accessibilityLabel(note.syncStatus == .conflict ? "Sync conflict" : "Pending backup")
                        }
                    }.font(.caption2).foregroundStyle(.secondary).padding(.top, 2)
                }
                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(17)
                .background {
                    shape.fill(.background)
                    shape.fill(LinearGradient(colors: [color.opacity(hovering ? 0.19 : 0.14), color.opacity(0.035)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
                .overlay(alignment: .leading) { Rectangle().fill(color.opacity(0.8)).frame(width: 3).accessibilityHidden(true) }
                .clipShape(shape)
                .overlay { shape.strokeBorder(color.opacity(hovering ? 0.52 : 0.24), lineWidth: 1) }
                .contentShape(shape)
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityIdentifier("source-" + note.id.uuidString)
            .accessibilityLabel([note.title, note.category, note.url?.host].compactMap { $0 }.joined(separator: ", "))

            Button(action: onPin) {
                Image(systemName: note.isPinned == true ? "pin.fill" : "pin")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(note.isPinned == true ? color : .secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(note.isPinned == true ? "Unpin " + note.title : "Pin " + note.title)
            .help(note.isPinned == true ? "Unpin source" : "Pin for reading")
        }
            if let onNotebook {
                Button(action: onNotebook) {
                    HStack(spacing: 7) {
                        Image(systemName: "book.pages").foregroundStyle(Color(hex: "70476E"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Visual notebook").font(.caption.weight(.semibold))
                            let page = SourceNotebook(note)
                            if let idea = page.steps.first {
                                Text(idea.title + " · " + idea.text).font(.caption2).lineLimit(1).foregroundStyle(Color(hex: "555968"))
                            } else if !page.concepts.isEmpty {
                                Text(page.concepts.prefix(3).joined(separator: " · ")).font(.caption2).lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption2)
                    }.padding(.horizontal, 12).padding(.vertical, 7).foregroundStyle(NotebookPaper.ink)
                        .background(NotebookPaper.paper, in: RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.brown.opacity(0.22)) }
                }.buttonStyle(.plain)
            }
        }
        .shadow(color: color.opacity(hovering ? 0.16 : 0.05), radius: hovering ? 7 : 3, y: hovering ? 3 : 1)
        .offset(y: hovering && !reduceMotion ? -2 : 0)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
        .sensoryFeedback(.selection, trigger: note.isPinned == true)
    }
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
    var sourceTint: Color {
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
