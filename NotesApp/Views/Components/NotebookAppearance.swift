import SwiftUI

enum NotebookTheme: String, CaseIterable {
    case daylight = "Daylight", midnight = "Midnight", clay = "Clay"
    static let preference = "visualNotebookTheme"
    static var current: Self { UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .daylight }
    struct Palette {
        let surface, panel, ink, muted, cover, coverInk, signal, accent: Color
        init(_ surface: String, _ panel: String, _ ink: String, _ muted: String, _ cover: String, _ coverInk: String, _ signal: String, _ accent: String) {
            self.surface = Color(hex: surface); self.panel = Color(hex: panel); self.ink = Color(hex: ink); self.muted = Color(hex: muted)
            self.cover = Color(hex: cover); self.coverInk = Color(hex: coverInk); self.signal = Color(hex: signal); self.accent = Color(hex: accent)
        }
    }
    var palette: Palette {
        switch self {
        case .daylight: return .init("FCFBF8","EAF0FF","192237","4C586D","233EA3","FFFFFF","FFDA86","244AAE")
        case .midnight: return .init("17232D","23353E","F1F6EC","B7C7CA","112B35","F3FFF5","B5F398","ABE897")
        case .clay: return .init("FFF7F2","FBE5D8","38202C","6C515B","65364F","FFF8F3","FFC697","8E3954")
        }
    }
}

enum NotebookLayout: String, CaseIterable {
    case briefing = "Briefing", conceptMap = "Concept map"
    static let preference = "visualNotebookLayout"
    static var current: Self { UserDefaults.standard.string(forKey: preference).flatMap(Self.init(rawValue:)) ?? .briefing }
}

struct NotebookDiagram: View {
    let topics: [String]
    let palette: NotebookTheme.Palette
    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width/2, y: size.height/2)
            let branches = Array(topics.dropFirst().prefix(4))
            let positions = anchors(branches.count, size: size)
            ZStack {
                Canvas { ctx, _ in
                    let radius = min(size.width * 0.21, size.height * 0.34)
                    for factor: CGFloat in [0.65, 1, 1.30] {
                        let r = radius * factor
                        ctx.stroke(Path(ellipseIn: CGRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r)), with: .color(palette.coverInk.opacity(0.20)), style: StrokeStyle(lineWidth: 0.8, dash: factor == 1 ? [] : [2, 4]))
                    }
                    for p in positions {
                        var arm = Path()
                        arm.move(to: center)
                        arm.addQuadCurve(to: p, control: CGPoint(x: (p.x+center.x)/2, y: p.y > center.y ? center.y+10 : center.y-10))
                        ctx.stroke(arm, with: .color(palette.signal.opacity(0.82)), lineWidth: 1.3)
                    }
                }
                VStack(spacing: 5) {
                    Image(systemName: "scope").font(.title3)
                    Text(topics.first ?? "Source").font(.caption.weight(.bold)).multilineTextAlignment(.center).lineLimit(3)
                }.padding(7).frame(width: min(94, size.width * 0.34)).foregroundStyle(palette.cover)
                    .background(palette.signal, in: RoundedRectangle(cornerRadius: 9))
                    .position(center)
                ForEach(Array(branches.enumerated()), id: \.offset) { i, topic in
                    Text(topic).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(3)
                        .padding(.horizontal, 4).padding(.vertical, 3).frame(width: min(118, size.width*0.38))
                        .background(palette.cover).foregroundStyle(palette.coverInk)
                        .position(positions[i])
                }
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("Concept map. " + topics.joined(separator: ", "))
    }

    private func anchors(_ count: Int, size: CGSize) -> [CGPoint] {
        let slots: [(CGFloat,CGFloat)] = count == 1 ? [(0.76,0.17)] : count == 2 ? [(0.23,0.17),(0.77,0.83)] : [(0.22,0.17),(0.78,0.83),(0.78,0.17),(0.22,0.83)]
        return slots.prefix(count).map { CGPoint(x: size.width*$0.0, y: size.height*$0.1) }
    }
}
