import SwiftUI

struct GraphCanvas: View {
    let graph: ResearchGraph
    let slice: ResearchGraph.Slice
    @Binding var selected: Int?
    let expand: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var motion: GraphMotion
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: MagnifyGesture.Value?
    @State private var pan = CGSize.zero
    @State private var initialPan = CGSize.zero
    @State private var dragging: Int?
    @State private var started = false
    @State private var animationRun = 0

    static let colors: [Color] = [.teal, .indigo, .orange, .purple, .blue, .pink, .green, .brown, .cyan]
    static func color(_ group: Int) -> Color { group < 0 ? .secondary : colors[group % colors.count] }

    init(graph: ResearchGraph, slice: ResearchGraph.Slice, selected: Binding<Int?>, expand: (() -> Void)?) {
        self.graph = graph
        self.slice = slice
        self._selected = selected
        self.expand = expand
        self._motion = State(initialValue: GraphMotion(graph: graph, slice: slice))
    }

    var body: some View {
        let layout = motion
        return VStack(spacing: 0) {
            GeometryReader { geo in
                let viewport = GraphViewport(size: geo.size, bounds: layout.homeBounds)
                let scale = clampedZoom(zoom * (pinch?.magnification ?? 1))
                let anchor = pinch?.startAnchor ?? .center
                let offset = viewport.bounded(viewport.zoomPan(from: zoom, to: scale, pan: pan, anchor: CGPoint(x: anchor.x * geo.size.width, y: anchor.y * geo.size.height)), scale: scale, points: layout.points)
                Canvas { context, size in paint(context, size, layout, viewport, scale, offset) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(dragGesture(viewport, size: geo.size))
                    .simultaneousGesture(MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value }
                        .onEnded { value in
                            let next = clampedZoom(zoom * value.magnification)
                            let p = CGPoint(x: geo.size.width*value.startAnchor.x, y: geo.size.height*value.startAnchor.y)
                            pan = viewport.bounded(viewport.zoomPan(from: zoom, to: next, pan: pan, anchor: p), scale: next, points: layout.points)
                            zoom = next
                        })
                    .onChange(of: selected) { _, value in
                        guard let value, let i = layout.local[value] else { return }
                        let point = viewport.screen(layout.points[i], scale: zoom, pan: offset)
                        if !viewport.plot.contains(point) {
                            pan = CGSize(width: offset.width + viewport.plot.midX - point.x,
                                         height: offset.height + viewport.plot.midY - point.y)
                        }
                    }
                    .onChange(of: geo.size) { _, _ in fit() }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Interactive community map")
                    .accessibilityIdentifier("graph-plot")
                    .accessibilityValue("\(slice.nodes.count) sources and \(slice.edges.count) connections. Use the source and community selectors to explore.")
            }
            Divider()
            HStack(spacing: 2) {
                Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(.secondary)
                Text("\(Int(zoom * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                control("Zoom out", "minus") { zoomTo(zoom * 0.8) }
                control("Fit graph", "viewfinder") { fit() }
                control("Zoom in", "plus") { zoomTo(zoom * 1.25) }
                if let expand { control("Expand graph", "arrow.up.left.and.arrow.down.right", expand) }
            }.padding(.horizontal, 12).background(.background)
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(.secondary.opacity(0.20)) }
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
        Button(action: action) { Image(systemName: symbol).frame(width: 40, height: 40).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(title).help(title)
    }

    private func clampedZoom(_ value: CGFloat) -> CGFloat { min(5, max(0.55, value)) }
    private func zoomTo(_ value: CGFloat) {
        let next = clampedZoom(value)
        pan = CGSize(width: pan.width*next/zoom, height: pan.height*next/zoom)
        zoom = next
    }
    private func fit() { pan = .zero; zoom = 1 }

    private func hit(_ p: CGPoint, _ viewport: GraphViewport, offset: CGSize) -> Int? {
        var closest: Int?, distance: CGFloat = 16
        for (i, node) in slice.nodes.enumerated() where i < motion.points.count {
            let at = viewport.screen(motion.points[i], scale: zoom, pan: offset)
            let d = hypot(at.x - p.x, at.y - p.y)
            if d < distance { distance = d; closest = node }
        }
        return closest
    }

    private func dragGesture(_ viewport: GraphViewport, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                guard pinch == nil else { return }
                if !started {
                    started = true
                    initialPan = viewport.bounded(pan, scale: zoom, points: motion.points)
                    dragging = hit(value.startLocation, viewport, offset: initialPan)
                    if dragging != nil { animationRun += 1 }
                }
                guard hypot(value.translation.width, value.translation.height) >= 3 else { return }
                if let dragging {
                    let p = CGPoint(x: min(max(8, value.location.x), max(8, size.width-8)),
                                    y: min(max(8, value.location.y), max(8, size.height-8)))
                    motion.drag(dragging, to: viewport.point(at: p, scale: zoom, pan: initialPan))
                } else {
                    pan = viewport.bounded(CGSize(width: initialPan.width + value.translation.width, height: initialPan.height + value.translation.height), scale: zoom, points: motion.points)
                }
            }
            .onEnded { value in
                if pinch == nil, started, hypot(value.translation.width, value.translation.height) < 6 {
                    selected = hit(value.startLocation, viewport, offset: initialPan)
                }
                if dragging != nil {
                    if reduceMotion { motion.settle() } else { animationRun += 1 }
                }
                dragging = nil
                started = false
            }
    }

    private func paint(_ context: GraphicsContext, _ size: CGSize, _ motion: GraphMotion, _ viewport: GraphViewport, _ scale: CGFloat, _ offset: CGSize) {
        guard motion.points.count == slice.nodes.count, !slice.nodes.isEmpty else { return }
        let positions = motion.points.map { viewport.screen($0, scale: scale, pan: offset) }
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
        context.stroke(faint, with: .color(.secondary.opacity(selectedVisible ? 0.065 : dense ? 0.22 : 0.32)), lineWidth: 0.7)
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
            var labels = [CGRect]()
            for group in graph.communities {
                guard let box = bounds[group.id], box.intersects(CGRect(origin: .zero, size: size)) else { continue }
                let text = context.resolve(Text(group.label).font(.caption2.weight(.semibold)).foregroundStyle(.primary))
                let measured = text.measure(in: CGSize(width: min(145, max(1, size.width - 18)), height: 36))
                let width = min(size.width - 8, measured.width + 10), height = measured.height + 4
                guard width > 0 else { continue }
                let x = min(max(4, box.midX - width/2), size.width - width - 4)
                for target in [box.minY - height - 6, box.maxY + 5] {
                    let y = min(max(3, target), size.height - height - 3)
                    let label = CGRect(x: x, y: y, width: width, height: height)
                    guard !labels.contains(where: { $0.insetBy(dx: -3, dy: -2).intersects(label) }) else { continue }
                    context.fill(Path(roundedRect: label, cornerRadius: 4), with: .color(.cardBackground.opacity(0.93)))
                    context.draw(text, in: label.insetBy(dx: 5, dy: 2))
                    labels.append(label)
                    break
                }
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
