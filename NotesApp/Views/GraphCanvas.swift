import SwiftUI

struct GraphCanvas: View {
    let graph: ResearchGraph
    let slice: ResearchGraph.Slice
    @Binding var selected: Int?
    let expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion = GraphMotion()
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var pan = CGSize.zero
    @State private var initialPan = CGSize.zero
    @State private var dragging: Int?
    @State private var started = false
    @State private var animationRun = 0

    static let colors: [Color] = [.teal, .indigo, .orange, .purple, .blue, .pink, .green, .brown, .cyan]
    static func color(_ group: Int) -> Color { group < 0 ? .secondary : colors[group % colors.count] }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomTrailing) {
                Canvas { context, size in paint(context, size) }
                    .contentShape(Rectangle())
                    .gesture(dragGesture(geo.size))
                    .simultaneousGesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { changeZoom($0.magnification) })
                    .accessibilityLabel("Interactive community map")
                    .accessibilityValue("\(slice.nodes.count) sources and \(slice.edges.count) connections. Use the source and community selectors to explore.")
                HStack(spacing: 0) {
                    control("Zoom out", "minus") { changeZoom(0.8) }
                    control("Fit graph", "viewfinder") {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { zoom = 1; pan = .zero }
                    }
                    control("Zoom in", "plus") { changeZoom(1.25) }
                    if let expand { control("Expand graph", "arrow.up.left.and.arrow.down.right", expand) }
                }
                .background(.regularMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(.secondary.opacity(0.16)) }.padding(9)
            }
        }
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.18)) }
        .onAppear { motion = GraphMotion(graph: graph, slice: slice) }
        .task(id: animationRun) {
            guard animationRun > 0, !reduceMotion else { return }
            for frame in 0..<90 {
                do { try await Task.sleep(for: .milliseconds(28)) } catch { return }
                let speed = motion.step(holding: dragging)
                if dragging == nil, frame > 5, speed < 0.00018 { motion.settle(); return }
            }
            if dragging == nil { motion.settle() }
        }
    }

    private func control(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 36, height: 36).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(title).help(title)
    }

    private var scale: CGFloat { min(5, max(0.55, zoom * pinch)) }
    private func changeZoom(_ factor: CGFloat) { zoom = min(5, max(0.55, zoom * factor)) }
    private func screen(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: (p.x - 0.5) * size.width * scale + size.width * 0.5 + pan.width,
                y: (p.y - 0.5) * size.height * scale + size.height * 0.5 + pan.height)
    }
    private func world(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: (p.x - pan.width - size.width * 0.5) / max(1, size.width * scale) + 0.5,
                y: (p.y - pan.height - size.height * 0.5) / max(1, size.height * scale) + 0.5)
    }
    private func hit(_ p: CGPoint, _ size: CGSize) -> Int? {
        var closest: Int?, distance: CGFloat = 14
        for (i, node) in slice.nodes.enumerated() where i < motion.points.count {
            let at = screen(motion.points[i], size)
            let d = hypot(at.x - p.x, at.y - p.y)
            if d < distance { distance = d; closest = node }
        }
        return closest
    }
    private func dragGesture(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if !started {
                    started = true
                    initialPan = pan
                    dragging = hit(value.startLocation, size)
                    if dragging != nil { animationRun += 1 }
                }
                guard hypot(value.translation.width, value.translation.height) >= 3 else { return }
                if let dragging { motion.drag(dragging, to: world(value.location, size)) }
                else { pan = CGSize(width: initialPan.width + value.translation.width, height: initialPan.height + value.translation.height) }
            }
            .onEnded { value in
                if hypot(value.translation.width, value.translation.height) < 6 { selected = hit(value.startLocation, size) }
                if dragging != nil {
                    if reduceMotion { motion.settle() } else { animationRun += 1 }
                }
                dragging = nil
                started = false
            }
    }

    private func paint(_ context: GraphicsContext, _ size: CGSize) {
        guard motion.points.count == slice.nodes.count, !slice.nodes.isEmpty else { return }
        let positions = motion.points.map { screen($0, size) }
        let selectedVisible = selected.flatMap { motion.local[$0] } != nil
        var adjacent = Set<Int>(), faint = Path(), references = Path(), active = Path(), selectedCitations = Path()
        var bounds = [Int: CGRect]()
        for (i, index) in slice.nodes.enumerated() {
            let group = graph.nodes[index].community
            let dot = CGRect(origin: positions[i], size: CGSize(width: 1, height: 1))
            bounds[group] = bounds[group]?.union(dot) ?? dot
        }
        for (id, box) in bounds where id >= 0 {
            let halo = Path(ellipseIn: box.insetBy(dx: -14, dy: -13))
            context.fill(halo, with: .color(Self.color(id).opacity(0.065)))
        }
        func segment(_ path: inout Path, _ a: CGPoint, _ b: CGPoint) { path.move(to: a); path.addLine(to: b) }
        for edge in slice.edges {
            guard let ia = motion.local[edge.a], let ib = motion.local[edge.b] else { continue }
            let a = positions[ia], b = positions[ib]
            if edge.a == selected || edge.b == selected {
                adjacent.insert(edge.a); adjacent.insert(edge.b)
                if edge.isCitation || edge.hasSourceLink { segment(&selectedCitations, a, b) } else { segment(&active, a, b) }
            } else if edge.isCitation || edge.hasSourceLink { segment(&references, a, b) }
            else { segment(&faint, a, b) }
        }
        let dense = slice.edges.count > slice.nodes.count * 4
        context.stroke(faint, with: .color(.secondary.opacity(selectedVisible ? 0.065 : dense ? 0.16 : 0.30)), lineWidth: 0.7)
        context.stroke(references, with: .color(.indigo.opacity(selectedVisible ? 0.25 : 0.70)), style: StrokeStyle(lineWidth: 1.15, dash: [4, 3]))
        context.stroke(active, with: .color(.primary.opacity(0.55)), lineWidth: 1.3)
        context.stroke(selectedCitations, with: .color(.indigo), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
        for (i, index) in slice.nodes.enumerated() {
            let n = graph.nodes[index], point = positions[i]
            let radius = min(8.5, 3.2 + log2(CGFloat(graph.incident[index].count + 1)) * 0.55) * min(1.4, max(0.8, sqrt(scale)))
            let circle = Path(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
            let highlighted = !selectedVisible || adjacent.contains(index) || index == selected
            context.fill(circle, with: .color(Self.color(n.community).opacity(highlighted ? 0.95 : 0.28)))
            if index == selected {
                context.stroke(Path(ellipseIn: CGRect(x: point.x-radius-3, y: point.y-radius-3, width: radius*2+6, height: radius*2+6)), with: .color(.primary), lineWidth: 1.7)
            }
        }
        if !selectedVisible {
            for group in graph.communities.prefix(7) where bounds[group.id] != nil {
                let box = bounds[group.id]!
                guard box.width > 35 || group.members.count >= 6 else { continue }
                let anchor = CGPoint(x: max(45, min(size.width-45, box.midX)), y: box.minY-8)
                guard anchor.y > 6, anchor.y < size.height-15 else { continue }
                context.draw(Text(group.label).font(.caption2.weight(.bold)).foregroundStyle(.primary), at: anchor, anchor: .bottom)
            }
        } else if let selected, let location = motion.local[selected] {
            let point = positions[location]
            let title = graph.nodes[selected].note.title
            let truncated = String(title.prefix(32)) + (title.count > 32 ? "…" : "")
            let text = context.resolve(Text(truncated).font(.caption.weight(.semibold)).foregroundStyle(.primary))
            let measured = text.measure(in: size)
            let x = min(max(point.x, measured.width/2+6), size.width-measured.width/2-6)
            let y = min(max(point.y-18, measured.height/2+5), size.height-measured.height/2-5)
            let box = CGRect(x: x-measured.width/2-5, y: y-measured.height/2-3, width: measured.width+10, height: measured.height+6)
            context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(.cardBackground))
            context.draw(text, at: CGPoint(x: x, y: y))
        }
    }
}
