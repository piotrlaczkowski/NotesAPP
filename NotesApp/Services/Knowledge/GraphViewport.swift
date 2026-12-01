import Foundation
import CoreGraphics

/// Maps the resting layout into the plot, leaving room for node rings and labels.
struct GraphViewport {
    let plot: CGRect
    let world: CGRect

    static func bounds(of points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        var x0 = first.x, x1 = first.x, y0 = first.y, y1 = first.y
        for p in points.dropFirst() {
            x0 = min(x0, p.x); x1 = max(x1, p.x)
            y0 = min(y0, p.y); y1 = max(y1, p.y)
        }
        let width = max(0.28, x1 - x0), height = max(0.28, y1 - y0)
        return CGRect(x: (x0 + x1 - width) / 2, y: (y0 + y1 - height) / 2, width: width, height: height)
    }

    init(size: CGSize, bounds: CGRect) {
        let x = min(25, size.width * 0.10), y = min(32, size.height * 0.14)
        plot = CGRect(x: x, y: y, width: max(1, size.width - 2*x), height: max(1, size.height - 2*y))
        world = bounds
    }

    func screen(_ p: CGPoint, scale: CGFloat, pan: CGSize) -> CGPoint {
        CGPoint(x: plot.midX + (p.x-world.midX) * plot.width / world.width * scale + pan.width,
                y: plot.midY + (p.y-world.midY) * plot.height / world.height * scale + pan.height)
    }

    func point(at p: CGPoint, scale: CGFloat, pan: CGSize) -> CGPoint {
        CGPoint(x: world.midX + (p.x-plot.midX-pan.width) * world.width / (plot.width*scale),
                y: world.midY + (p.y-plot.midY-pan.height) * world.height / (plot.height*scale))
    }

    func zoomPan(from old: CGFloat, to new: CGFloat, pan: CGSize, anchor: CGPoint) -> CGSize {
        let relative = new/old
        return CGSize(width: (anchor.x-plot.midX) * (1-relative) + pan.width*relative,
                      height: (anchor.y-plot.midY) * (1-relative) + pan.height*relative)
    }

    func bounded(_ proposed: CGSize, scale: CGFloat, points: [CGPoint]) -> CGSize {
        var correction = CGSize.zero, best = CGFloat.infinity
        for p in points {
            let at = screen(p, scale: scale, pan: proposed)
            let dx = min(max(at.x, plot.minX), plot.maxX) - at.x
            let dy = min(max(at.y, plot.minY), plot.maxY) - at.y
            let distance = dx*dx + dy*dy
            if distance == 0 { return proposed }
            if distance < best { best = distance; correction = CGSize(width: dx, height: dy) }
        }
        return CGSize(width: proposed.width + correction.width, height: proposed.height + correction.height)
    }
}
