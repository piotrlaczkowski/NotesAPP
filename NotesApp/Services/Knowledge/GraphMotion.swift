import Foundation
import CoreGraphics

/// Normalized coordinates keep the layout usable at different window sizes and zoom levels.
struct GraphMotion {
    var points = [CGPoint]()
    private var resting = [CGPoint]()
    private var velocity = [CGPoint]()
    private var springs = [(a: Int, b: Int, length: CGFloat, strength: CGFloat)]()
    private(set) var homeBounds = GraphViewport.bounds(of: [])
    var local = [Int: Int]()
    var anchors = [Int: CGPoint]()

    init() {}

    init(graph: ResearchGraph, slice: ResearchGraph.Slice) {
        local = Dictionary(uniqueKeysWithValues: slice.nodes.enumerated().map { ($0.element, $0.offset) })
        let grouped = Dictionary(grouping: slice.nodes) { graph.nodes[$0].community }
        var groups: [(id: Int, members: [Int])] = grouped.map { (id: $0.key, members: $0.value) }
        groups.sort { lhs, rhs in
            if lhs.members.count == rhs.members.count { return lhs.id < rhs.id }
            return lhs.members.count > rhs.members.count
        }
        // Keep isolated sources at the edge instead of suggesting a scientific community among them.
        if let separate = groups.firstIndex(where: { $0.id == -1 }) { groups.append(groups.remove(at: separate)) }
        let weights = groups.map { CGFloat($0.members.count) + 1.5 }
        var rectangles = Array(repeating: CGRect.zero, count: groups.count)
        func partition(_ range: Range<Int>, rect: CGRect) {
            guard range.count > 1 else { if let i = range.first { rectangles[i] = rect }; return }
            let total = weights[range].reduce(0, +)
            var half = range.lowerBound + 1
            var weight = weights[range.lowerBound]
            while half < range.upperBound - 1 && abs(weight + weights[half] - total/2) < abs(weight - total/2) {
                weight += weights[half]
                half += 1
            }
            let horizontal = rect.width >= rect.height
            let length = (horizontal ? rect.width : rect.height) * weight / total
            let (first, rest) = rect.divided(atDistance: length, from: horizontal ? .minXEdge : .minYEdge)
            partition(range.lowerBound..<half, rect: first)
            partition(half..<range.upperBound, rect: rest)
        }
        partition(groups.indices, rect: CGRect(x: 0.035, y: 0.07, width: 0.93, height: 0.86))
        points = Array(repeating: .zero, count: slice.nodes.count)
        for (i, group) in groups.enumerated() {
            let rect = rectangles[i]
            let center = CGPoint(x: rect.midX, y: rect.midY)
            anchors[group.id] = center
            let members = group.members.sorted {
                let left = graph.incident[$0].count, right = graph.incident[$1].count
                return left == right ? $0 < $1 : left > right
            }
            for (rank, node) in members.enumerated() {
                let r = sqrt(CGFloat(rank) / CGFloat(members.count))
                let angle = CGFloat(rank) * 2.39996323 + CGFloat(i)
                points[local[node]!] = CGPoint(x: center.x + cos(angle) * r * rect.width * 0.45,
                                                y: center.y + sin(angle) * r * rect.height * 0.43)
            }
        }
        homeBounds = GraphViewport.bounds(of: points)
        resting = points
        velocity = Array(repeating: .zero, count: points.count)
        for edge in slice.edges {
            guard let a = local[edge.a], let b = local[edge.b] else { continue }
            let d = hypot(points[a].x - points[b].x, points[a].y - points[b].y)
            let degree = max(graph.incident[edge.a].count, graph.incident[edge.b].count, 1)
            springs.append((a, b, d, 0.22 / sqrt(CGFloat(degree))))
        }
    }

    mutating func drag(_ node: Int, to point: CGPoint) {
        guard let i = local[node] else { return }
        points[i] = point
        velocity[i] = .zero
    }

    mutating func settle() {
        points = resting
        velocity = Array(repeating: .zero, count: points.count)
    }

    @discardableResult mutating func step(holding node: Int?) -> CGFloat {
        var force = points.indices.map { i in CGPoint(x: (resting[i].x - points[i].x) * 0.045,
                                                      y: (resting[i].y - points[i].y) * 0.045) }
        for link in springs {
            let dx = points[link.b].x - points[link.a].x, dy = points[link.b].y - points[link.a].y
            let distance = max(0.0001, hypot(dx, dy))
            let pull = (distance - link.length) / distance * link.strength
            let x = dx * pull, y = dy * pull
            force[link.a].x += x; force[link.a].y += y
            force[link.b].x -= x; force[link.b].y -= y
        }
        let held = node.flatMap { local[$0] }
        var speed: CGFloat = 0
        for i in points.indices where i != held {
            velocity[i].x = min(0.045, max(-0.045, (velocity[i].x + force[i].x) * 0.73))
            velocity[i].y = min(0.045, max(-0.045, (velocity[i].y + force[i].y) * 0.73))
            points[i].x += velocity[i].x
            points[i].y += velocity[i].y
            speed = max(speed, hypot(velocity[i].x, velocity[i].y))
        }
        return speed
    }
}
