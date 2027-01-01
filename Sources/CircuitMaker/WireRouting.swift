import SwiftUI

enum WireRouting {
    private final class CachedRoute: NSObject {
        let points: [CGPoint]
        init(_ points: [CGPoint]) { self.points = points }
    }
    private static let cache: NSCache<NSString, CachedRoute> = {
        let cache = NSCache<NSString, CachedRoute>()
        cache.countLimit = 512
        return cache
    }()
    static func endpoint(_ key: String, parts: [Part]) -> (point: CGPoint, direction: CGPoint)? {
        let fields = key.split(separator: ":").map(String.init)
        guard fields.count >= 2, let part = parts.first(where: { $0.id == fields[0] }) else { return nil }
        let local: CGPoint
        let direction: CGPoint
        if fields.count == 3, fields[1] == "hole" {
            let label = fields[2].prefix { !$0.isNumber }
            guard let row = Int(fields[2].dropFirst(label.count)), (1...30).contains(row) else { return nil }
            local = part.hole(String(label), row)
            direction = CGPoint(x: 0, y: -1)
        } else {
            guard let pin = part.localPin(fields[1]) else { return nil }
            local = pin
            if part.kind == .custom, part.schematic,
               let definitionPin = part.definition?.pins.first(where: { $0.number == fields[1] }) {
                let angle = definitionPin.angle * .pi / 180
                direction = CGPoint(x: -cos(angle), y: sin(angle))
            } else {
                direction = part.pins.count == 1 ? CGPoint(x: 0, y: -1)
                    : CGPoint(x: pin.x < part.size.width / 2 ? -1 : 1, y: 0)
            }
        }
        let angle = part.rotation * .pi / 180
        return (part.world(local), CGPoint(x: direction.x * cos(angle) - direction.y * sin(angle),
                                            y: direction.x * sin(angle) + direction.y * cos(angle)))
    }
    static func route(_ wire: Wire, parts: [Part], override: [CGPoint]? = nil) -> [CGPoint] {
        guard let a = endpoint(wire.from, parts: parts), let b = endpoint(wire.to, parts: parts) else { return [] }
        if let override { return orthogonal([a.point] + override + [b.point]) }
        if let points = wire.waypoints { return orthogonal([a.point] + points.map(\.point) + [b.point]) }
        let geometry = parts.map { "\($0.id),\($0.x),\($0.y),\($0.rotation),\($0.schematic)" }.joined(separator: ";")
        let cacheKey = "\(wire.from)|\(wire.to)|\(geometry)" as NSString
        if let cached = cache.object(forKey: cacheKey) { return cached.points }
        let lead = 20.0
        let p = CGPoint(x: a.point.x + a.direction.x * lead, y: a.point.y + a.direction.y * lead)
        let q = CGPoint(x: b.point.x + b.direction.x * lead, y: b.point.y + b.direction.y * lead)
        let midX = (p.x + q.x) / 2, midY = (p.y + q.y) / 2
        let excluded = Set([wire.from, wire.to].compactMap { $0.split(separator: ":").first.map(String.init) })
        let obstacles = parts.filter { $0.kind != .breadboard && !excluded.contains($0.id) }.map { part -> CGRect in
            let corners = [CGPoint.zero, CGPoint(x: part.size.width, y: 0),
                           CGPoint(x: 0, y: part.size.height), CGPoint(x: part.size.width, y: part.size.height)].map(part.world)
            return corners.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }.insetBy(dx: -10, dy: -10)
        }
        var candidates: [[CGPoint]] = [
            [a.point, p, CGPoint(x: midX, y: p.y), CGPoint(x: midX, y: q.y), q, b.point],
            [a.point, p, CGPoint(x: p.x, y: midY), CGPoint(x: q.x, y: midY), q, b.point],
            [a.point, p, CGPoint(x: q.x, y: p.y), q, b.point],
            [a.point, p, CGPoint(x: p.x, y: q.y), q, b.point]
        ]
        for rect in obstacles {
            for x in [rect.minX - 12, rect.maxX + 12] {
                candidates.append([a.point, p, CGPoint(x: x, y: p.y), CGPoint(x: x, y: q.y), q, b.point])
            }
            for y in [rect.minY - 12, rect.maxY + 12] {
                candidates.append([a.point, p, CGPoint(x: p.x, y: y), CGPoint(x: q.x, y: y), q, b.point])
            }
        }
        func score(_ points: [CGPoint]) -> Double {
            zip(points, points.dropFirst()).reduce(0) { total, pair in
                let (u, v) = pair
                let hits = obstacles.filter { intersects(u, v, rect: $0) }.count
                return total + hypot(u.x - v.x, u.y - v.y) + Double(hits) * 10000 + 8
            }
        }
        let result = simplify(candidates.min { score($0) < score($1) } ?? [a.point, p, q, b.point])
        cache.setObject(CachedRoute(result), forKey: cacheKey)
        return result
    }
    private static func intersects(_ a: CGPoint, _ b: CGPoint, rect: CGRect) -> Bool {
        if abs(a.x - b.x) < 0.01 {
            return a.x > rect.minX && a.x < rect.maxX && max(a.y, b.y) > rect.minY && min(a.y, b.y) < rect.maxY
        }
        return a.y > rect.minY && a.y < rect.maxY && max(a.x, b.x) > rect.minX && min(a.x, b.x) < rect.maxX
    }
    static func orthogonal(_ points: [CGPoint]) -> [CGPoint] {
        guard let first = points.first else { return [] }
        var result = [first]
        for next in points.dropFirst() {
            let last = result.last!
            if abs(last.x - next.x) > 0.01 && abs(last.y - next.y) > 0.01 {
                let horizontal = result.count < 2 || abs(result[result.count - 2].y - last.y) < 0.01
                result.append(horizontal ? CGPoint(x: next.x, y: last.y) : CGPoint(x: last.x, y: next.y))
            }
            result.append(next)
        }
        return simplify(result)
    }
    static func simplify(_ points: [CGPoint]) -> [CGPoint] {
        var result: [CGPoint] = []
        for p in points {
            if let last = result.last, hypot(last.x - p.x, last.y - p.y) < 0.01 { continue }
            while result.count >= 2 {
                let a = result[result.count - 2], b = result[result.count - 1]
                let cross = (b.x - a.x) * (p.y - b.y) - (b.y - a.y) * (p.x - b.x)
                let dot = (b.x - a.x) * (p.x - b.x) + (b.y - a.y) * (p.y - b.y)
                if abs(cross) < 0.01 && dot >= 0 { result.removeLast() } else { break }
            }
            result.append(p)
        }
        return result
    }
    static func distance(_ point: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
        guard length > 0 else { return hypot(point.x - a.x, point.y - a.y) }
        let t = max(0, min(1, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
        return hypot(point.x - a.x - t * dx, point.y - a.y - t * dy)
    }
    static func moveSegment(_ points: [CGPoint], index: Int, offset: CGFloat) -> [CGPoint] {
        guard index >= 0, index + 1 < points.count else { return points }
        let horizontal = abs(points[index].y - points[index + 1].y) < 0.01
        var a = points[index], b = points[index + 1]
        if horizontal { a.y += offset; b.y += offset }
        else { a.x += offset; b.x += offset }
        var result = Array(points.prefix(index))
        if index == 0 { result.append(points[0]) }
        result += [a, b]
        if index + 1 == points.count - 1 { result.append(points[points.count - 1]) }
        else { result += points.dropFirst(index + 2) }
        return simplify(result)
    }
    static func path(_ points: [CGPoint], radius: CGFloat = 7) -> Path {
        Path { path in
            guard let first = points.first else { return }
            path.move(to: first)
            guard points.count > 2 else { if let last = points.last { path.addLine(to: last) }; return }
            for i in 1..<(points.count - 1) {
                let a = points[i - 1], b = points[i], c = points[i + 1]
                let ab = hypot(b.x - a.x, b.y - a.y), bc = hypot(c.x - b.x, c.y - b.y)
                guard ab > 0, bc > 0 else { continue }
                let r = min(radius, ab / 2, bc / 2)
                let before = CGPoint(x: b.x + (a.x - b.x) * r / ab, y: b.y + (a.y - b.y) * r / ab)
                let after = CGPoint(x: b.x + (c.x - b.x) * r / bc, y: b.y + (c.y - b.y) * r / bc)
                path.addLine(to: before); path.addQuadCurve(to: after, control: b)
            }
            if let last = points.last { path.addLine(to: last) }
        }
    }
}
