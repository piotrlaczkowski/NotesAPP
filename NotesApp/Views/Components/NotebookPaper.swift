import SwiftUI
import ImageIO
import CryptoKit
import UniformTypeIdentifiers

struct NotebookPaper: View {
    let note: Note
    let wide: Bool
    var theme: NotebookTheme = .daylight
    var layout: NotebookLayout = .briefing
    var illustration: CGImage?
    private var p: NotebookTheme.Palette { theme.palette }
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize: DynamicTypeSize

    var body: some View {
        let page = SourceNotebook(note)
        let columns = wide && !typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 0) {
            cover(page, columns: columns)
            VStack(alignment: .leading, spacing: columns ? 24 : 20) {
                if layout == .briefing {
                    statement(page.finding == nil ? "At a glance" : "Main finding", page.finding ?? page.summary)
                    let steps = page.steps.filter { $0.text != page.finding }
                    if !steps.isEmpty { stages(steps, columns: columns, connected: false) }
                } else {
                    if !page.steps.isEmpty { stages(page.steps, columns: false, connected: true) }
                    else { statement("At a glance", page.summary) }
                }
                let ideas = note.displayedWikiBrief?.insights ?? note.keyInsights
                if !ideas.isEmpty { facts("Main ideas", "lightbulb", Array(ideas.prefix(3))) }
                if !page.evidence.isEmpty || !page.limitations.isEmpty {
                    let flow = columns && !page.evidence.isEmpty && !page.limitations.isEmpty
                        ? AnyLayout(HStackLayout(alignment: .top, spacing: 22)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                    flow {
                        if !page.evidence.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                heading("Evidence", "chart.xyaxis.line")
                                if let value = page.reportedMeasure {
                                    Text(value).font(.system(.title, design: .rounded).weight(.bold)).foregroundStyle(p.accent)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                factLines(Array(page.evidence.prefix(3)))
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if !page.limitations.isEmpty { facts("Limits", "scope", Array(page.limitations.prefix(3))) }
                    }
                    .padding(columns ? 19 : 14).background(p.panel, in: RoundedRectangle(cornerRadius: 12))
                }
                if !page.nextSteps.isEmpty { facts("Try next", "arrow.forward.circle", Array(page.nextSteps.prefix(3))) }
                else if let recommendation = page.sourceRecommendation { facts("Source recommendation", "arrow.forward.circle", [recommendation]) }
                else if !page.applications.isEmpty { facts("Possible application", "arrow.forward.circle", [page.applications]) }
                if !page.openQuestions.isEmpty { facts("Open questions", "questionmark.bubble", Array(page.openQuestions.prefix(2))) }
                if page.finding != nil, !page.summary.isEmpty, page.finding != page.summary {
                    VStack(alignment: .leading, spacing: 6) {
                        heading("Context", "text.alignleft")
                        Text(page.summary).font(.callout).foregroundStyle(p.muted)
                    }
                }
                if let url = note.url {
                    Rectangle().fill(p.ink.opacity(0.13)).frame(height: 1)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "arrow.up.right").font(.caption.bold())
                        Text(url.absoluteString).font(.caption).multilineTextAlignment(.leading)
                    }.foregroundStyle(p.accent).contentShape(Rectangle())
                        .onTapGesture { openURL(url) }.accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isLink).accessibilityAction { openURL(url) }
                }
            }.padding(columns ? 27 : 17)
        }
        .foregroundStyle(p.ink).frame(maxWidth: .infinity, alignment: .leading)
        .background(p.surface).clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(p.ink.opacity(0.14)) }
    }

    private func cover(_ page: SourceNotebook, columns: Bool) -> some View {
        let paired = columns && layout == .briefing
        let composition = paired ? AnyLayout(HStackLayout(alignment: .center, spacing: 20)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 15))
        return VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .firstTextBaseline) {
                Label(note.category ?? "Source", systemImage: "square.3.layers.3d")
                Spacer()
                Text(note.dateCreated, format: .dateTime.month(.abbreviated).day().year())
            }.font(.caption.weight(.semibold)).foregroundStyle(p.signal)
            Rectangle().fill(p.coverInk.opacity(0.28)).frame(height: 1)
            composition {
                VStack(alignment: .leading, spacing: 9) {
                    if let host = note.url?.host { Text(host.replacingOccurrences(of: "www.", with: "")).font(.caption.monospaced()).foregroundStyle(p.coverInk.opacity(0.82)) }
                    Text(note.title).font(.system(columns ? .largeTitle : .title2, design: .default).weight(.bold))
                        .tracking(-0.65).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if layout == .briefing, let illustration {
                    Image(decorative: illustration, scale: 1).resizable().aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 10)).frame(maxWidth: paired ? 275 : .infinity)
                        .accessibilityLabel("Concept illustration for " + note.title)
                } else if !page.concepts.isEmpty {
                    NotebookDiagram(topics: page.concepts, palette: p)
                        .frame(maxWidth: paired ? 262 : .infinity).frame(height: columns ? (paired ? 159 : 192) : 148)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(columns ? 25 : 17)
            .foregroundStyle(p.coverInk).background(p.cover)
    }

    @ViewBuilder private func statement(_ label: String, _ text: String) -> some View {
        if !text.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text(label.uppercased()).font(.caption.bold()).tracking(1.3).foregroundStyle(p.accent)
                Text(text).font(.system(wide ? .title2 : .title3, design: .serif).weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stages(_ steps: [SourceNotebook.Step], columns: Bool, connected: Bool) -> some View {
        let flow = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 17)) : AnyLayout(VStackLayout(alignment: .leading, spacing: connected ? 0 : 13))
        return flow {
            ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        Image(systemName: step.title == "Problem" ? "questionmark" : step.title == "Approach" ? "point.3.connected.trianglepath.dotted" : "flag.fill")
                            .font(.caption.bold()).frame(width: 26, height: 26).foregroundStyle(p.accent)
                            .background(p.panel, in: Circle())
                        if connected, index < steps.count - 1 { Rectangle().fill(p.accent.opacity(0.4)).frame(width: 2) }
                    }.accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.title).font(.subheadline.bold()).foregroundStyle(p.accent)
                        Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }.padding(.bottom, connected && index < steps.count - 1 ? 17 : 0)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func heading(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.subheadline.bold()).foregroundStyle(p.accent)
    }
    private func facts(_ title: String, _ symbol: String, _ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 7) { heading(title, symbol); factLines(values) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func factLines(_ values: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if values.count > 1 { Text("•").foregroundStyle(p.accent) }
                    Text(value).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    nonisolated static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotesApp/Visual Notebooks", isDirectory: true)
    }

    @MainActor static func export(_ note: Note) throws -> URL {
        let art = NotebookIllustration.read(for: note.id, revision: IllustrationBrief(note).fingerprint)
        return try export(note, theme: .current, layout: .current, art: art)
    }

    @MainActor static func export(_ note: Note, theme: NotebookTheme, layout: NotebookLayout, art: NotebookIllustration?, force: Bool = false, directory output: URL = directory) throws -> URL {
        let title = String(KnowledgeIndex.normalize(note.title).replacingOccurrences(of: " ", with: "-").prefix(68))
        var name = (title.nonEmpty ?? "notebook") + "-" + note.id.uuidString.prefix(8)
        if theme != .daylight || layout != .briefing { name += "-" + theme.rawValue.lowercased() + "-" + KnowledgeIndex.normalize(layout.rawValue).replacingOccurrences(of: " ", with: "-") }
        let file = output.appendingPathComponent(name + ".png")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let hash = try SHA256.hash(data: encoder.encode(note)).map { String(format: "%02x", $0) }.joined()
        let revision = ["NotesApp notebook 5", theme.rawValue, layout.rawValue, layout == .briefing ? art?.id.uuidString ?? "diagram" : "map", hash].joined(separator: "|")
        if !force, FileManager.default.fileExists(atPath: file.path), let src = CGImageSourceCreateWithURL(file as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
           let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any],
           png[kCGImagePropertyPNGDescription as String] as? String == revision { return file }
        let content = NotebookPaper(note: note, wide: true, theme: theme, layout: layout, illustration: art?.image)
            .frame(width: 720).fixedSize(horizontal: false, vertical: true).padding(12)
            .background(theme.palette.surface).environment(\.colorScheme, theme == .midnight ? .dark : .light)
            .environment(\.dynamicTypeSize, .large)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let bytes = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: revision]] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
        try (bytes as Data).write(to: file, options: .atomic)
        return file
    }
}
