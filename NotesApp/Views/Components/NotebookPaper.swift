import SwiftUI
import ImageIO
import CryptoKit
import UniformTypeIdentifiers

struct NotebookPaper: View {
    let note: Note
    let wide: Bool
    static let paper = Color(hex: "FFF8E9")
    static let ink = Color(hex: "292C3C")
    private let muted = Color(hex: "555968")
    private let plum = Color(hex: "70476E")
    private let ocean = Color(hex: "246678")
    private let ochre = Color(hex: "81591B")

    var body: some View {
        let page = SourceNotebook(note)
        VStack(alignment: .leading, spacing: wide ? 18 : 15) {
            HStack {
                Label(note.category ?? "Source", systemImage: "book.pages").font(.subheadline.weight(.semibold))
                Spacer()
                Text(note.dateCreated, format: .dateTime.month(.abbreviated).day().year()).font(.caption)
            }.foregroundStyle(plum)
            Text(note.title).font(.system(wide ? .largeTitle : .title2, design: .serif).weight(.bold)).fixedSize(horizontal: false, vertical: true)
            if !page.summary.isEmpty { Text(page.summary).font(.body) }
            if !page.concepts.isEmpty { conceptMap(page.concepts) }
            if !page.steps.isEmpty {
                let layout = wide && page.steps.count > 1 ? AnyLayout(HStackLayout(alignment: .top, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                layout {
                    ForEach(Array(page.steps.enumerated()), id: \.element.id) { index, step in
                        if index > 0 {
                            Image(systemName: wide ? "arrow.right" : "arrow.down").font(.caption.bold()).foregroundStyle(muted)
                                .padding(wide ? .top : .leading, wide ? 13 : 10).accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text(step.title).font(.caption.weight(.bold)).foregroundStyle(ocean)
                            Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                            .background(ocean.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(ocean.opacity(0.27)) }
                    }
                }
            }
            let highlights = (note.displayedWikiBrief?.insights ?? note.keyInsights).prefix(3).map { SourceNotebook.shorten($0, to: 205) }
            if !highlights.isEmpty { block("Main ideas", "lightbulb", highlights, plum) }
            if !page.evidence.isEmpty { block("Evidence", "chart.xyaxis.line", Array(page.evidence.prefix(2)), ocean) }
            if !page.limitations.isEmpty { block("Limits", "magnifyingglass", Array(page.limitations.prefix(2)), muted) }
            if !page.nextSteps.isEmpty { block("Try next", "arrow.forward.circle", Array(page.nextSteps.prefix(2)), ochre) }
            else if let recommendation = page.sourceRecommendation { block("Source recommendation", "arrow.forward.circle", [recommendation], ochre) }
            else if !page.applications.isEmpty { block("Possible application", "arrow.forward.circle", [page.applications], ochre) }
            if !page.openQuestions.isEmpty { block("Open question", "questionmark.bubble", Array(page.openQuestions.prefix(1)), plum) }
            if let url = note.url {
                Divider()
                Text(url.absoluteString).font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
        }.foregroundStyle(Self.ink)
            .padding(.leading, wide ? 43 : 24).padding(.trailing, wide ? 28 : 15).padding(.vertical, wide ? 28 : 17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                Canvas { ctx, size in
                    var lines = Path()
                    for y in stride(from: CGFloat(18), through: size.height, by: 25) {
                        lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    ctx.stroke(lines, with: .color(ocean.opacity(0.09)), lineWidth: 0.65)
                    var margin = Path()
                    let x: CGFloat = wide ? 24 : 12
                    margin.move(to: CGPoint(x: x, y: 0)); margin.addLine(to: CGPoint(x: x, y: size.height))
                    ctx.stroke(margin, with: .color(plum.opacity(0.23)), lineWidth: 1)
                }.background(Self.paper)
            }.clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(ochre.opacity(0.24)) }
            .environment(\.colorScheme, .light)
    }

    private func conceptMap(_ topics: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Concept map", systemImage: "point.3.connected.trianglepath.dotted").font(.caption.weight(.bold)).foregroundStyle(ocean)
            GeometryReader { geo in
                let size = geo.size
                let center = CGPoint(x: size.width * (topics.count > 1 ? 0.25 : 0.5), y: size.height / 2)
                let branches = Array(topics.dropFirst())
                let positions = branches.indices.map { i in CGPoint(x: size.width * 0.76, y: size.height * (CGFloat(i) + 0.5) / CGFloat(branches.count)) }
                ZStack {
                    Path { p in
                        for point in positions {
                            p.move(to: center)
                            p.addCurve(to: point, control1: CGPoint(x: size.width * 0.52, y: center.y),
                                       control2: CGPoint(x: size.width * 0.52, y: point.y))
                        }
                    }.stroke(ocean.opacity(0.52), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    Text(topics[0]).font(.callout.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                        .padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: size.width * 0.45)
                        .background(ocean, in: Capsule()).position(center)
                    ForEach(Array(branches.enumerated()), id: \.offset) { i, word in
                        Text(word).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Self.paper, in: Capsule())
                            .overlay { Capsule().strokeBorder(plum.opacity(0.38)) }.position(positions[i])
                    }
                }
            }.frame(height: CGFloat(max(1, topics.count - 1)) * 27 + 6)
        }.accessibilityElement(children: .combine)
    }

    private func block(_ title: String, _ symbol: String, _ values: [String], _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(color)
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                HStack(alignment: .firstTextBaseline, spacing: 7) { Text("•").foregroundStyle(color); Text(value).font(.callout) }
            }
        }
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("NotesApp/Visual Notebooks", isDirectory: true)
    }

    @MainActor static func export(_ note: Note) throws -> URL {
        let title = String(KnowledgeIndex.normalize(note.title).replacingOccurrences(of: " ", with: "-").prefix(68))
        let file = directory.appendingPathComponent((title.nonEmpty ?? "notebook") + "-" + note.id.uuidString.prefix(8) + ".png")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let revision = "NotesApp notebook 2 " + (try SHA256.hash(data: encoder.encode(note))).map { String(format: "%02x", $0) }.joined()
        if FileManager.default.fileExists(atPath: file.path), let source = CGImageSourceCreateWithURL(file as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any],
           png[kCGImagePropertyPNGDescription as String] as? String == revision { return file }
        let content = NotebookPaper(note: note, wide: true).frame(width: 720).fixedSize(horizontal: false, vertical: true)
            .padding(12).background(paper).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        guard let image = renderer.cgImage else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(target, image, [kCGImagePropertyPNGDictionary: [kCGImagePropertyPNGDescription: revision]] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
        try (bytes as Data).write(to: file, options: .atomic)
        return file
    }
}
