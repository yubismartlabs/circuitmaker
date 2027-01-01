import Foundation
import ECADCore

enum ECADCanvasGeometry {
    static let grid = 2.54
    static func snap(_ p: ECADPoint, step: Double = grid) -> ECADPoint {
        guard step > 0 else { return p }
        return .init(x: (p.x/step).rounded()*step, y: (p.y/step).rounded()*step)
    }
    static func distance(_ a: ECADPoint, _ b: ECADPoint) -> Double { hypot(a.x-b.x, a.y-b.y) }
    static func project(_ p: ECADPoint, _ a: ECADPoint, _ b: ECADPoint) -> ECADPoint {
        let dx = b.x-a.x, dy = b.y-a.y, d = dx*dx+dy*dy
        guard d > 0 else { return a }
        let t = max(0, min(1, ((p.x-a.x)*dx+(p.y-a.y)*dy)/d))
        return .init(x: a.x+t*dx,y: a.y+t*dy)
    }
    static func point(_ end: ECADWireEnd, in doc: ECADDocument) -> ECADPoint? {
        switch end {
        case let .pin(pin):
            guard let c = doc.components.first(where: { $0.id == pin.componentID }),
                  let p = c.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber }) else { return nil }
            return c.schematicWorld(p.position)
        case let .junction(id): return doc.junctions.first { $0.id == id }?.position
        case let .port(id): return doc.ports.first { $0.id == id }?.position
        case let .sheetEntry(id): return doc.sheetEntries.first { $0.id == id }?.position
        }
    }
    static func sheet(_ end: ECADWireEnd, in doc: ECADDocument) -> UUID? {
        switch end {
        case let .pin(p): return doc.components.first { $0.id == p.componentID }?.sheetID
        case let .junction(id): return doc.junctions.first { $0.id == id }?.sheetID
        case let .port(id): return doc.ports.first { $0.id == id }?.sheetID
        case let .sheetEntry(id):
            guard let child = doc.sheetEntries.first(where: { $0.id == id })?.childSheetID else { return nil }
            return doc.sheets.first { $0.id == child }?.parentID
        }
    }
    static func endpoints(in doc: ECADDocument, sheet: UUID) -> [ECADWireEnd] {
        var result: [ECADWireEnd] = []
        for c in doc.components where c.sheetID == sheet {
            result += c.symbol.pins.map { .pin(.init(c.id,$0.pinNumber)) }
        }
        result += doc.junctions.filter { $0.sheetID == sheet }.map { .junction($0.id) }
        result += doc.ports.filter { $0.sheetID == sheet }.map { .port($0.id) }
        for e in doc.sheetEntries where doc.sheets.first(where: { $0.id == e.childSheetID })?.parentID == sheet {
            result.append(.sheetEntry(e.id))
        }
        return result
    }
    static func nearestEnd(_ p: ECADPoint, in doc: ECADDocument, sheet: UUID, tolerance: Double) -> ECADWireEnd? {
        endpoints(in: doc, sheet: sheet).compactMap { end -> (ECADWireEnd, Double)? in
            guard let q = point(end, in: doc) else { return nil }
            let d = distance(p,q); return d <= tolerance ? (end,d) : nil
        }.min { $0.1 < $1.1 }?.0
    }
    static func orthogonal(_ points: [ECADPoint]) -> [ECADPoint] {
        guard let first = points.first else { return [] }
        var result = [first]
        for p in points.dropFirst() {
            guard let last = result.last, last != p else { continue }
            if last.x != p.x && last.y != p.y {
                let previous = result.count > 1 ? result[result.count-2] : nil
                let vertical = previous?.x == last.x
                result.append(vertical ? .init(x: last.x,y: p.y) : .init(x: p.x,y: last.y))
            }
            result.append(p)
            while result.count >= 3 {
                let a = result[result.count-3], b = result[result.count-2], c = result[result.count-1]
                let collinear = (a.x == b.x && b.x == c.x) || (a.y == b.y && b.y == c.y)
                if collinear { result.remove(at: result.count-2) } else { break }
            }
        }
        return result
    }

    // MARK: - Wire routing

    private static let keepoutMargin = 1.0
    private static let stubClearance = 0.35
    private static let pointKeepout = 0.6
    private static let laneOffset = 1.27
    private static let detourPadding = 6.0
    private static let bendPenalty = 0.6
    private static let crossingPenalty = 18.0
    private static let overlapPenaltyPerMM = 12.0
    private static let epsilon = 1e-9

    private struct Rect {
        let minX: Double
        let maxX: Double
        let minY: Double
        let maxY: Double
        func containsStrict(_ p: ECADPoint) -> Bool {
            p.x > minX + epsilon && p.x < maxX - epsilon &&
            p.y > minY + epsilon && p.y < maxY - epsilon
        }
        func intersects(_ other: Rect) -> Bool {
            maxX > other.minX + epsilon && minX < other.maxX - epsilon &&
            maxY > other.minY + epsilon && minY < other.maxY - epsilon
        }
    }
    private struct Obstacle {
        let componentID: UUID?
        let terminal: ECADWireEnd?
        let rect: Rect
    }
    private struct WireSegment {
        let a: ECADPoint
        let b: ECADPoint
    }
    private struct Anchor {
        let point: ECADPoint
        let componentID: UUID?
        /// Direction code of the outward pin stub (1 +x, 2 -x, 3 +y, 4 -y, 0 none).
        let direction: Int
    }

    private static func symbolPoints(of c: ECADComponent) -> [ECADPoint] {
        var points: [ECADPoint] = [c.schematicPosition]
        for g in c.symbol.graphics {
            let locals: [ECADPoint]
            switch g {
            case let .line(a, b), let .rectangle(a, b), let .ellipse(a, b):
                locals = [a, b]
            case let .arc(a, b, c):
                locals = [a, b, c]
            case let .polyline(p):
                locals = p
            case let .text(_, p):
                locals = [p]
            }
            points += locals.map(c.schematicWorld)
        }
        for p in c.symbol.pins {
            let angle = p.angle * .pi / 180
            let inner = ECADPoint(x: p.position.x + cos(angle) * p.length,
                                  y: p.position.y - sin(angle) * p.length)
            points.append(c.schematicWorld(p.position))
            points.append(c.schematicWorld(inner))
        }
        return points
    }

    private static func obstacles(in doc: ECADDocument, sheet: UUID) -> [Obstacle] {
        var result: [Obstacle] = []
        for c in doc.components where c.sheetID == sheet {
            // A symbol without graphics is just a standalone pin (and is used by
            // lightweight fixtures); there is no body for a wire to avoid.
            let shapes = c.symbol.graphics.filter { if case .text = $0 { return false }; return true }
            guard !shapes.isEmpty else { continue }
            let points = symbolPoints(of: c)
            guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
                  let minY = points.map(\.y).min(), let maxY = points.map(\.y).max() else { continue }
            let rect = Rect(minX: minX - keepoutMargin, maxX: maxX + keepoutMargin,
                            minY: minY - keepoutMargin, maxY: maxY + keepoutMargin)
            result.append(Obstacle(componentID: c.id, terminal: nil, rect: rect))
        }
        func addPoint(_ p: ECADPoint, terminal: ECADWireEnd, halfSize: Double = pointKeepout) {
            let rect = Rect(minX: p.x - halfSize, maxX: p.x + halfSize,
                            minY: p.y - halfSize, maxY: p.y + halfSize)
            result.append(Obstacle(componentID: nil, terminal: terminal, rect: rect))
        }
        // Reserve every pin's departure stub so later wires cannot terminate on
        // (or run through) another pin's exit point.
        var pinAnchors: [(end: ECADWireEnd, point: ECADPoint)] = []
        for c in doc.components where c.sheetID == sheet {
            for pin in c.symbol.pins {
                let end = ECADWireEnd.pin(PinReference(c.id, pin.pinNumber))
                let point = c.schematicWorld(pin.position)
                let stub = anchor(for: end, at: point, in: doc, obstacles: result)
                pinAnchors.append((end, stub.point))
            }
        }
        for anchor in pinAnchors { addPoint(anchor.point, terminal: anchor.end) }
        // Fixed connection points (ports, junctions, sheet entries) are obstacles
        // for wires that do not terminate on them; a wire crossing a port dot
        // would otherwise read as an accidental connection.
        for port in doc.ports where port.sheetID == sheet {
            addPoint(port.position, terminal: .port(port.id))
        }
        for junction in doc.junctions where junction.sheetID == sheet {
            addPoint(junction.position, terminal: .junction(junction.id))
        }
        for entry in doc.sheetEntries {
            guard let child = doc.sheets.first(where: { $0.id == entry.childSheetID }),
                  child.parentID == sheet else { continue }
            addPoint(entry.position, terminal: .sheetEntry(entry.id))
        }
        return result
    }

    /// True when an orthogonal segment passes through the strict interior of a
    /// rectangle. Travel along a rectangle boundary is allowed.
    private static func crossesInterior(_ a: ECADPoint, _ b: ECADPoint, _ r: Rect) -> Bool {
        if abs(a.y - b.y) <= epsilon {
            guard a.y > r.minY + epsilon && a.y < r.maxY - epsilon else { return false }
            let lo = max(min(a.x, b.x), r.minX)
            let hi = min(max(a.x, b.x), r.maxX)
            return hi - lo > epsilon
        }
        if abs(a.x - b.x) <= epsilon {
            guard a.x > r.minX + epsilon && a.x < r.maxX - epsilon else { return false }
            let lo = max(min(a.y, b.y), r.minY)
            let hi = min(max(a.y, b.y), r.maxY)
            return hi - lo > epsilon
        }
        let seg = Rect(minX: min(a.x, b.x), maxX: max(a.x, b.x),
                       minY: min(a.y, b.y), maxY: max(a.y, b.y))
        return seg.intersects(r)
    }

    /// Finds the point where a wire leaves a component pin. The pin endpoint sits
    /// inside the component keep-out rectangle (the rectangle is padded by
    /// `keepoutMargin`), so a short outward stub carries the wire clear of the
    /// symbol before the grid router takes over.
    private static func anchor(for end: ECADWireEnd, at point: ECADPoint,
                               in doc: ECADDocument, obstacles: [Obstacle]) -> Anchor {
        guard case let .pin(pin) = end,
              let c = doc.components.first(where: { $0.id == pin.componentID }),
              let symbolPin = c.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber }),
              let own = obstacles.first(where: { $0.componentID == c.id }),
              own.rect.containsStrict(point) else {
            return Anchor(point: point, componentID: nil, direction: 0)
        }
        let angle = symbolPin.angle * .pi / 180
        let rotation = c.schematicRotation * .pi / 180
        let localX = -cos(angle), localY = sin(angle)
        let worldX = localX * cos(rotation) - localY * sin(rotation)
        let worldY = localX * sin(rotation) + localY * cos(rotation)
        var dx = 0.0, dy = 0.0
        if abs(worldX) >= abs(worldY) { dx = worldX >= 0 ? 1 : -1 }
        else { dy = worldY >= 0 ? 1 : -1 }

        let r = own.rect
        var exitDistance = 0.0
        if dx > 0 { exitDistance = max(0, r.maxX - point.x) }
        else if dx < 0 { exitDistance = max(0, point.x - r.minX) }
        else if dy > 0 { exitDistance = max(0, r.maxY - point.y) }
        else if dy < 0 { exitDistance = max(0, point.y - r.minY) }
        let length = exitDistance + stubClearance
        let stub = ECADPoint(x: point.x + dx * length, y: point.y + dy * length)
        let direction: Int
        if dx > 0 { direction = 1 }
        else if dx < 0 { direction = 2 }
        else if dy > 0 { direction = 3 }
        else { direction = 4 }
        for other in obstacles where other.componentID != c.id && other.terminal != end {
            if crossesInterior(point, stub, other.rect) {
                return Anchor(point: point, componentID: c.id, direction: direction)
            }
        }
        return Anchor(point: stub, componentID: c.id, direction: direction)
    }

    private static func segments(of path: [ECADPoint]) -> [WireSegment] {
        guard path.count >= 2 else { return [] }
        var result: [WireSegment] = []
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            if abs(a.x - b.x) > epsilon || abs(a.y - b.y) > epsilon {
                result.append(WireSegment(a: a, b: b))
            }
        }
        return result
    }

    /// Soft cost for sharing or crossing already routed wires. Overlaps are
    /// expensive (wires should not merge visually); crossings are discouraged but
    /// still allowed when a detour would be unreasonable.
    private static func wirePenalty(from p: ECADPoint, to q: ECADPoint,
                                    existing: [WireSegment]) -> Double {
        let horizontal = abs(p.y - q.y) <= epsilon
        let x0 = min(p.x, q.x), x1 = max(p.x, q.x)
        let y0 = min(p.y, q.y), y1 = max(p.y, q.y)
        var penalty = 0.0
        for seg in existing {
            let sx0 = min(seg.a.x, seg.b.x), sx1 = max(seg.a.x, seg.b.x)
            let sy0 = min(seg.a.y, seg.b.y), sy1 = max(seg.a.y, seg.b.y)
            let segHorizontal = abs(seg.a.y - seg.b.y) <= epsilon
            if horizontal {
                if segHorizontal {
                    guard abs(seg.a.y - p.y) <= 1e-6 else { continue }
                    let overlap = min(x1, sx1) - max(x0, sx0)
                    if overlap > 1e-6 { penalty += overlap * overlapPenaltyPerMM }
                } else {
                    let x = seg.a.x
                    if x >= x0 - epsilon && x <= x1 + epsilon &&
                        p.y >= sy0 - epsilon && p.y <= sy1 + epsilon {
                        penalty += crossingPenalty
                    }
                }
            } else {
                if segHorizontal {
                    let y = seg.a.y
                    if y >= y0 - epsilon && y <= y1 + epsilon &&
                        p.x >= sx0 - epsilon && p.x <= sx1 + epsilon {
                        penalty += crossingPenalty
                    }
                } else {
                    guard abs(seg.a.x - p.x) <= 1e-6 else { continue }
                    let overlap = min(y1, sy1) - max(y0, sy0)
                    if overlap > 1e-6 { penalty += overlap * overlapPenaltyPerMM }
                }
            }
        }
        return penalty
    }

    private struct MinHeap {
        private var items: [(f: Double, state: Int)] = []
        var isEmpty: Bool { items.isEmpty }
        mutating func push(f: Double, state: Int) {
            items.append((f, state))
            var i = items.count - 1
            while i > 0 {
                let parent = (i - 1) / 2
                if items[parent].f <= items[i].f { break }
                items.swapAt(parent, i)
                i = parent
            }
        }
        mutating func pop() -> (f: Double, state: Int)? {
            guard !items.isEmpty else { return nil }
            let top = items[0]
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let left = 2 * i + 1, right = left + 1
                    var smallest = i
                    if left < items.count && items[left].f < items[smallest].f { smallest = left }
                    if right < items.count && items[right].f < items[smallest].f { smallest = right }
                    if smallest == i { break }
                    items.swapAt(i, smallest)
                    i = smallest
                }
            }
            return top
        }
    }

    private static func bounds(of segment: WireSegment) -> Rect {
        Rect(minX: min(segment.a.x, segment.b.x), maxX: max(segment.a.x, segment.b.x),
             minY: min(segment.a.y, segment.b.y), maxY: max(segment.a.y, segment.b.y))
    }

    /// The core router routes between two points that are already outside component
    /// keep-out rectangles. It searches a Hanan-style orthogonal grid built from the
    /// endpoints, nearby obstacle boundaries, clearance lanes and existing wire
    /// tracks, with bend, crossing and overlap penalties so the result reads like a
    /// hand-drawn schematic wire.
    private static func routeCore(from s: ECADPoint, to t: ECADPoint,
                                  initialDirection: Int, forbiddenArrivalDirection: Int,
                                  obstacles: [Obstacle], existing: [WireSegment]) -> [ECADPoint]? {
        if abs(s.x - t.x) <= epsilon && abs(s.y - t.y) <= epsilon { return [s] }
        let searchBox = Rect(minX: min(s.x, t.x) - detourPadding,
                             maxX: max(s.x, t.x) + detourPadding,
                             minY: min(s.y, t.y) - detourPadding,
                             maxY: max(s.y, t.y) + detourPadding)
        // Keep a little margin beyond the primary search box so lanes around nearby
        // tracks and keep-outs are always available as detour candidates.
        let gridMargin = laneOffset * 2
        let gridBox = Rect(minX: searchBox.minX - gridMargin, maxX: searchBox.maxX + gridMargin,
                           minY: searchBox.minY - gridMargin, maxY: searchBox.maxY + gridMargin)
        let relevantObstacles = obstacles.filter { $0.rect.intersects(gridBox) }
        let relevantSegments = existing.filter { bounds(of: $0).intersects(gridBox) }
        if relevantObstacles.isEmpty && relevantSegments.isEmpty {
            return simplify(orthogonal([s, t]))
        }

        var xSet = Set<Double>([s.x, t.x])
        var ySet = Set<Double>([s.y, t.y])
        for obstacle in relevantObstacles {
            let r = obstacle.rect
            for x in [r.minX - laneOffset, r.minX, r.maxX, r.maxX + laneOffset] { xSet.insert(x) }
            for y in [r.minY - laneOffset, r.minY, r.maxY, r.maxY + laneOffset] { ySet.insert(y) }
        }
        for segment in relevantSegments {
            let sx0 = min(segment.a.x, segment.b.x), sx1 = max(segment.a.x, segment.b.x)
            let sy0 = min(segment.a.y, segment.b.y), sy1 = max(segment.a.y, segment.b.y)
            if abs(segment.a.y - segment.b.y) <= epsilon {
                let y = segment.a.y
                ySet.insert(y); ySet.insert(y - laneOffset); ySet.insert(y + laneOffset)
                xSet.insert(sx0); xSet.insert(sx1)
            } else {
                let x = segment.a.x
                xSet.insert(x); xSet.insert(x - laneOffset); xSet.insert(x + laneOffset)
                ySet.insert(sy0); ySet.insert(sy1)
            }
        }
        let xs = xSet.sorted(), ys = ySet.sorted()
        guard let si = xs.firstIndex(where: { abs($0 - s.x) <= epsilon }),
              let sj = ys.firstIndex(where: { abs($0 - s.y) <= epsilon }),
              let ti = xs.firstIndex(where: { abs($0 - t.x) <= epsilon }),
              let tj = ys.firstIndex(where: { abs($0 - t.y) <= epsilon }) else { return nil }

        let nx = xs.count, ny = ys.count
        let rects = obstacles.map(\.rect)
        let startNode = si * ny + sj
        let targetNode = ti * ny + tj
        if startNode == targetNode { return [s] }

        func nodeBlocked(_ i: Int, _ j: Int) -> Bool {
            if (i == si && j == sj) || (i == ti && j == tj) { return false }
            let p = ECADPoint(x: xs[i], y: ys[j])
            return rects.contains { $0.containsStrict(p) }
        }
        func edgeClear(_ p: ECADPoint, _ q: ECADPoint) -> Bool {
            !rects.contains { crossesInterior(p, q, $0) }
        }

        // Direction states: 0 unset, 1 +x, 2 -x, 3 +y, 4 -y. Reversing 180° on the
        // same track is never useful and creates little back-tracking nubs, so it
        // is excluded.
        let states = nx * ny * 5
        var dist = [Double](repeating: .infinity, count: states)
        var previous = [Int](repeating: -1, count: states)
        var closed = [Bool](repeating: false, count: states)
        let startState = startNode * 5 + initialDirection
        dist[startState] = 0
        var heap = MinHeap()
        heap.push(f: abs(s.x - t.x) + abs(s.y - t.y), state: startState)
        let moves: [(di: Int, dj: Int, dir: Int)] = [(1, 0, 1), (-1, 0, 2), (0, 1, 3), (0, -1, 4)]
        func isReversal(_ from: Int, _ to: Int) -> Bool {
            (from == 1 && to == 2) || (from == 2 && to == 1) ||
                (from == 3 && to == 4) || (from == 4 && to == 3)
        }
        var goal: Int?

        while let item = heap.pop() {
            let state = item.state
            if closed[state] { continue }
            closed[state] = true
            let node = state / 5
            let direction = state % 5
            let i = node / ny, j = node % ny
            if node == targetNode {
                // Arriving along the pin's outward direction would immediately
                // backtrack over its exit stub; accept a different approach.
                if forbiddenArrivalDirection == 0 || direction != forbiddenArrivalDirection {
                    goal = state
                    break
                }
                continue
            }
            let p = ECADPoint(x: xs[i], y: ys[j])
            let g = dist[state]
            for move in moves {
                let ni = i + move.di, nj = j + move.dj
                guard ni >= 0, ni < nx, nj >= 0, nj < ny else { continue }
                if nodeBlocked(ni, nj) { continue }
                let q = ECADPoint(x: xs[ni], y: ys[nj])
                guard edgeClear(p, q) else { continue }
                if isReversal(direction, move.dir) { continue }
                var step = abs(q.x - p.x) + abs(q.y - p.y)
                step += wirePenalty(from: p, to: q, existing: relevantSegments)
                if direction != 0 && direction != move.dir { step += bendPenalty }
                let nextState = (ni * ny + nj) * 5 + move.dir
                let candidate = g + step
                if candidate + 1e-12 < dist[nextState] {
                    dist[nextState] = candidate
                    previous[nextState] = state
                    let heuristic = abs(xs[ni] - t.x) + abs(ys[nj] - t.y)
                    heap.push(f: candidate + heuristic, state: nextState)
                }
            }
        }
        guard let goal else { return nil }
        var points: [ECADPoint] = []
        var cursor = goal
        while cursor != -1 {
            let node = cursor / 5
            points.append(ECADPoint(x: xs[node / ny], y: ys[node % ny]))
            if cursor == startState { break }
            cursor = previous[cursor]
        }
        points.reverse()
        return simplify(points)
    }

    private static func routeAutoWire(_ wire: ECADWire, in doc: ECADDocument,
                                      obstacles: [Obstacle], existing: [WireSegment]) -> [ECADPoint] {
        guard let a = point(wire.from, in: doc), let b = point(wire.to, in: doc) else { return [] }
        let start = anchor(for: wire.from, at: a, in: doc, obstacles: obstacles)
        let end = anchor(for: wire.to, at: b, in: doc, obstacles: obstacles)
        // A wire may attach at its own ports/junctions; other fixed points stay
        // protected so the route does not pass through them.
        let terminals: Set<ECADWireEnd> = [wire.from, wire.to]
        let routedObstacles = obstacles.filter { obstacle in
            guard let terminal = obstacle.terminal else { return true }
            return !terminals.contains(terminal)
        }
        let core = routeCore(from: start.point, to: end.point,
                             initialDirection: start.direction,
                             forbiddenArrivalDirection: end.direction,
                             obstacles: routedObstacles, existing: existing)
            ?? simplify(orthogonal([start.point, end.point]))
        var full = [a]
        full.append(contentsOf: core)
        full.append(b)
        return simplify(full)
    }

    /// Routes every wire in the document. Wires with stored waypoints keep their
    /// shape; automatic wires are obstacle-aware and avoid overlapping earlier
    /// wires where possible.
    static func routedPaths(in doc: ECADDocument) -> [UUID: [ECADPoint]] {
        var result: [UUID: [ECADPoint]] = [:]
        var obstaclesBySheet: [UUID: [Obstacle]] = [:]
        var segmentsBySheet: [UUID: [WireSegment]] = [:]

        func cachedObstacles(for sheet: UUID) -> [Obstacle] {
            if let cached = obstaclesBySheet[sheet] { return cached }
            let computed = ECADCanvasGeometry.obstacles(in: doc, sheet: sheet)
            obstaclesBySheet[sheet] = computed
            return computed
        }

        // Fixed-shape wires are laid down first so automatic wires avoid them.
        for wire in doc.wires where !wire.points.isEmpty {
            guard let a = point(wire.from, in: doc), let b = point(wire.to, in: doc) else {
                result[wire.id] = []
                continue
            }
            let routed = simplify(orthogonal([a] + wire.points + [b]))
            result[wire.id] = routed
            let sheetID = sheet(wire.from, in: doc) ?? sheet(wire.to, in: doc) ?? ECADSheet.rootID
            segmentsBySheet[sheetID, default: []].append(contentsOf: segments(of: routed))
        }
        // Short connections (such as pin-to-port links) are routed first so longer
        // nets can plan around them.
        let autoWires: [(offset: Int, wire: ECADWire, span: Double)] = doc.wires.enumerated().compactMap { offset, wire in
            guard wire.points.isEmpty,
                  let a = point(wire.from, in: doc), let b = point(wire.to, in: doc) else { return nil }
            return (offset, wire, abs(a.x - b.x) + abs(a.y - b.y))
        }.sorted { lhs, rhs in
            if abs(lhs.span - rhs.span) > epsilon { return lhs.span < rhs.span }
            return lhs.offset < rhs.offset
        }
        for entry in autoWires {
            let wire = entry.wire
            let sheetID = sheet(wire.from, in: doc) ?? sheet(wire.to, in: doc) ?? ECADSheet.rootID
            let routed = routeAutoWire(wire, in: doc,
                                       obstacles: cachedObstacles(for: sheetID),
                                       existing: segmentsBySheet[sheetID] ?? [])
            result[wire.id] = routed
            segmentsBySheet[sheetID, default: []].append(contentsOf: segments(of: routed))
        }
        return result
    }

    static func path(_ wire: ECADWire, in doc: ECADDocument) -> [ECADPoint] {
        routedPaths(in: doc)[wire.id] ?? []
    }

    static func nearestWire(_ p: ECADPoint, in doc: ECADDocument, sheet: UUID, tolerance: Double)
        -> (wire: Int, segment: Int, point: ECADPoint)? {
        let paths = routedPaths(in: doc)
        var best: (Int, Int, ECADPoint)?, distanceBest = tolerance
        for (i,w) in doc.wires.enumerated() where self.sheet(w.from,in: doc) == sheet {
            let points = paths[w.id] ?? []
            guard points.count >= 2 else { continue }
            for j in 0..<(points.count-1) {
                let q = project(p,points[j],points[j+1]), d = distance(p,q)
                if d <= distanceBest { best = (i,j,q); distanceBest = d }
            }
        }
        return best.map { ($0.0,$0.1,$0.2) }
    }

    static func connectedPin(from start: ECADWireEnd, in doc: ECADDocument) -> PinReference? {
        var queue = [start], seen = Set<ECADWireEnd>()
        while let end = queue.popLast() {
            guard seen.insert(end).inserted else { continue }
            if case let .pin(pin) = end { return pin }
            for w in doc.wires {
                if w.from == end { queue.append(w.to) }
                if w.to == end { queue.append(w.from) }
            }
            for e in doc.sheetEntries {
                if end == .sheetEntry(e.id) { queue.append(.port(e.portID)) }
                if end == .port(e.portID) { queue.append(.sheetEntry(e.id)) }
            }
        }
        return nil
    }
    /// Create a junction when connecting to a wire, splitting its route at the connection.
    static func attach(_ p: ECADPoint, in doc: inout ECADDocument, sheet: UUID, tolerance: Double) -> ECADWireEnd {
        if let end = nearestEnd(p,in: doc,sheet: sheet,tolerance: tolerance) { return end }
        if let hit = nearestWire(p,in: doc,sheet: sheet,tolerance: tolerance) {
            let w = doc.wires[hit.wire], route = path(w,in: doc)
            let q = hit.point
            if let first = route.first, distance(q,first) < 0.0001 { return w.from }
            if let last = route.last, distance(q,last) < 0.0001 { return w.to }
            let junction = ECADJunction(position: q, sheetID: sheet)
            doc.junctions.append(junction)
            let left = orthogonal(Array(route[...hit.segment]) + [q])
            let right = orthogonal([q] + Array(route[(hit.segment+1)...]))
            doc.wires[hit.wire].to = .junction(junction.id)
            doc.wires[hit.wire].points = Array(left.dropFirst().dropLast())
            doc.wires.append(ECADWire(from: .junction(junction.id), to: w.to, points: Array(right.dropFirst().dropLast())))
            return .junction(junction.id)
        }
        let j = ECADJunction(position: p, sheetID: sheet)
        doc.junctions.append(j)
        return .junction(j.id)
    }

    /// Removes duplicate and collinear points while preserving intentional
    /// direction changes (including doubling back).
    private static func simplify(_ points: [ECADPoint]) -> [ECADPoint] {
        var result: [ECADPoint] = []
        for p in points {
            if let last = result.last,
               abs(last.x - p.x) <= epsilon && abs(last.y - p.y) <= epsilon { continue }
            if result.count >= 2 {
                let a = result[result.count - 2], b = result[result.count - 1]
                let sameX = abs(a.x - b.x) <= epsilon && abs(b.x - p.x) <= epsilon
                let sameY = abs(a.y - b.y) <= epsilon && abs(b.y - p.y) <= epsilon
                if sameX || sameY {
                    let dot = (b.x - a.x) * (p.x - b.x) + (b.y - a.y) * (p.y - b.y)
                    if dot >= -epsilon {
                        result[result.count - 1] = p
                        continue
                    }
                }
            }
            result.append(p)
        }
        return result
    }
}
