import Foundation

public enum ECADGraphicGeometry {
    /// Joins touching outline segments, retaining only closed, non-self-intersecting contours.
    public static func closedContours(_ graphics: [ECADGraphic], tolerance: Double = 0.005) -> [[ECADPoint]] {
        var paths = graphics.flatMap(paths).filter { $0.count >= 2 }
        guard paths.count <= 5000 else { return [] }
        var result: [[ECADPoint]] = []
        func close(_ a: ECADPoint, _ b: ECADPoint) -> Bool { ECADGeometry.distance(a,b) <= tolerance }
        while var chain = paths.popLast() {
            while let first = chain.first, let last = chain.last, !close(first,last) {
                guard let i = paths.firstIndex(where: { p in p.first.map { close($0,last) } == true || p.last.map { close($0,last) } == true }) else { break }
                var next = paths.remove(at: i)
                if next.first.map({ close($0,last) }) != true { next.reverse() }
                chain += next.dropFirst()
            }
            if chain.count >= 4, let first = chain.first, let last = chain.last, close(first,last) {
                chain.removeLast()
                if ECADGeometry.validPolygon(chain) { result.append(chain) }
            }
        }
        return result.sorted { area($0) > area($1) }
    }
    public static func area(_ p: [ECADPoint]) -> Double {
        guard p.count >= 3 else { return 0 }
        return abs(p.indices.reduce(0) { sum,i in
            let a = p[i], b = p[(i+1)%p.count]; return sum+a.x*b.y-b.x*a.y
        })/2
    }
    /// Returns polylines in local millimeters. Text is handled separately by the renderer.
    public static func paths(_ graphic: ECADGraphic) -> [[ECADPoint]] {
        switch graphic {
        case let .line(a,b): return [[a,b]]
        case let .polyline(p): return [p]
        case let .rectangle(a,b): return [[a,.init(x: b.x,y: a.y),b,.init(x: a.x,y: b.y),a]]
        case let .ellipse(a,b):
            let cx = (a.x+b.x)/2, cy = (a.y+b.y)/2, rx = abs(b.x-a.x)/2, ry = abs(b.y-a.y)/2
            return [(0...64).map { i in
                let t = Double(i)*2 * .pi/64
                return .init(x: cx+rx*cos(t),y: cy+ry*sin(t))
            }]
        case let .arc(a,m,b):
            let d = 2*(a.x*(m.y-b.y)+m.x*(b.y-a.y)+b.x*(a.y-m.y))
            guard abs(d) > 1e-9 else { return [[a,m,b]] }
            let aa = a.x*a.x+a.y*a.y, mm = m.x*m.x+m.y*m.y, bb = b.x*b.x+b.y*b.y
            let x = (aa*(m.y-b.y)+mm*(b.y-a.y)+bb*(a.y-m.y))/d
            let y = (aa*(b.x-m.x)+mm*(a.x-b.x)+bb*(m.x-a.x))/d
            let start = atan2(a.y-y,a.x-x), mid = atan2(m.y-y,m.x-x), end = atan2(b.y-y,b.x-x)
            func positive(_ t: Double) -> Double { let v = t.truncatingRemainder(dividingBy: 2 * .pi); return v < 0 ? v+2 * .pi : v }
            let ccw = positive(end-start), sweep = positive(mid-start) <= ccw ? ccw : ccw-2 * .pi
            let r = hypot(a.x-x,a.y-y)
            return [(0...32).map { i in
                let t = start+sweep*Double(i)/32
                return .init(x: x+r*cos(t),y: y+r*sin(t))
            }]
        case .text: return []
        }
    }
}
