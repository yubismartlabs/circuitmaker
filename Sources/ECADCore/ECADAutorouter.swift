import Foundation

public struct ECADAutorouteOptions: Sendable {
    /// Grid resolution in millimeters. Nil derives a resolution from the board size.
    public var cellSize: Double?
    /// Cost of changing layers through a via, measured in grid cells.
    public var viaCost: Double
    /// Limit routing to these resolved net names. Nil routes every net with airwires.
    public var nets: Set<String>?
    public init(cellSize: Double? = nil, viaCost: Double = 14, nets: Set<String>? = nil) {
        self.cellSize = cellSize; self.viaCost = viaCost; self.nets = nets
    }
}

public struct ECADAutorouteFailure: Equatable, Sendable {
    public var net: String
    public var from: PinReference
    public var to: PinReference
    public var reason: String
}

public struct ECADAutorouteResult: Sendable {
    /// A copy of the input document with the routed traces and vias appended.
    public var document: ECADDocument
    public var routed: Int
    public var skipped: Int
    public var failures: [ECADAutorouteFailure]
    public var addedTraces: Int
    public var addedVias: Int
    public var addedLength: Double
}

/// A grid-based multi-layer maze router. It routes each remaining airwire independently,
/// avoids foreign copper using net-class clearances, and places through vias through the
/// full copper stack when changing layers. Existing copper is never moved or removed.
public enum ECADAutorouter {
    private struct Entry {
        var f: Double
        var g: Double
        var state: Int
    }
    private struct MinHeap {
        private var items: [Entry] = []
        var isEmpty: Bool { items.isEmpty }
        mutating func push(_ entry: Entry) {
            items.append(entry)
            var i = items.count - 1
            while i > 0 {
                let parent = (i - 1) / 2
                if items[parent].f <= items[i].f { break }
                items.swapAt(parent, i); i = parent
            }
        }
        mutating func pop() -> Entry? {
            guard !items.isEmpty else { return nil }
            let result = items[0], last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1
                    var m = i
                    if l < items.count && items[l].f < items[m].f { m = l }
                    if r < items.count && items[r].f < items[m].f { m = r }
                    if m == i { break }
                    items.swapAt(i, m); i = m
                }
            }
            return result
        }
    }

    public static func route(_ snapshot: ECADSnapshot, options: ECADAutorouteOptions = .init()) -> ECADAutorouteResult {
        let board = snapshot.document.board
        var working = snapshot.document
        let result = ECADAutorouteResult(document: working, routed: 0, skipped: 0, failures: [],
                                         addedTraces: 0, addedVias: 0, addedLength: 0)
        guard board.outline.count >= 3 else { return result }
        var netByPin: [PinReference: String] = [:]
        for (name, net) in snapshot.nets { for pin in net.pins { netByPin[pin] = name } }

        let box = ECADBox(board.outline)
        let width = max(1, box.maxX - box.minX), height = max(1, box.maxY - box.minY)
        var cell = options.cellSize.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? max(0.15, max(width, height) / 320)
        while ceil(width / cell) * ceil(height / cell) > 500_000 { cell *= 1.2 }
        let cols = max(1, Int(ceil(width / cell))), rows = max(1, Int(ceil(height / cell)))
        let plane = cols * rows
        let layers = board.copperLayers
        let layerIndex = Dictionary(uniqueKeysWithValues: layers.enumerated().map { ($0.element, $0.offset) })
        let origin = ECADPoint(x: box.minX, y: box.minY)
        func center(_ cellIndex: Int) -> ECADPoint {
            let ix = cellIndex % cols, iy = cellIndex / cols
            return ECADPoint(x: origin.x + (Double(ix) + 0.5) * cell, y: origin.y + (Double(iy) + 0.5) * cell)
        }
        func cellIndex(_ p: ECADPoint) -> Int? {
            let ix = Int(floor((p.x - origin.x) / cell)), iy = Int(floor((p.y - origin.y) / cell))
            guard ix >= 0, iy >= 0, ix < cols, iy < rows else { return nil }
            return iy * cols + ix
        }
        func range(lo: Double, hi: Double, origin: Double, count: Int) -> ClosedRange<Int>? {
            let a = max(0, Int(ceil((lo - origin) / cell - 0.5)))
            let b = min(count - 1, Int(floor((hi - origin) / cell - 0.5)))
            return a <= b ? a...b : nil
        }

        // Distance from each cell center to the board edge, or -1 outside the outline.
        let outline = board.outline
        var edgeDistance = [Double](repeating: -1, count: plane)
        for cellIdx in 0..<plane {
            if Task.isCancelled { return result }
            let p = center(cellIdx)
            guard ECADGeometry.inside(p, outline) else { continue }
            var best = Double.infinity
            for i in outline.indices {
                best = min(best, ECADGeometry.pointSegment(p, outline[i], outline[(i + 1) % outline.count]))
            }
            edgeDistance[cellIdx] = best
        }
        let maxClearance = ECADRules.maximumClearance(board)
        let epsilon = 0.000001

        struct PadTarget {
            var center: ECADPoint
            var layers: [PCBLayer]
        }
        func padTarget(_ pin: PinReference) -> PadTarget? {
            guard let c = snapshot.document.components.first(where: { $0.id == pin.componentID }),
                  let placement = working.placements[c.id] else { return nil }
            let numbers = c.padNumbers(for: pin.pinNumber)
            guard let pad = c.footprint.pads.first(where: { numbers.contains($0.padNumber) }) else { return nil }
            let surface: PCBLayer = placement.bottom ? .bottomCopper : .topCopper
            let padLayers = (pad.drillDiameter ?? 0) > 0 ? layers.filter { layerIndex[$0] != nil } : (layerIndex[surface] == nil ? [] : [surface])
            return PadTarget(center: placement.world(pad.position), layers: padLayers)
        }

        var airwires = snapshot.airwires.filter { $0.start != nil && $0.end != nil }
        if let allowed = options.nets {
            airwires = airwires.filter { netByPin[$0.from].map(allowed.contains) ?? false }
        }
        func airwireLength(_ a: ECADAirwire) -> Double {
            guard let s = a.start, let e = a.end else { return .infinity }
            return ECADGeometry.distance(s, e)
        }
        airwires.sort { lhs, rhs in
            let a = airwireLength(lhs), b = airwireLength(rhs)
            return a == b ? lhs.from < rhs.from : a < b
        }

        var routed = 0, skipped = 0, addedTraces = 0, addedVias = 0
        var addedLength = 0.0
        var failures: [ECADAutorouteFailure] = []

        for airwire in airwires {
            if Task.isCancelled { break }
            guard let net = netByPin[airwire.from], netByPin[airwire.to] == net else {
                failures.append(.init(net: "?", from: airwire.from, to: airwire.to, reason: "Airwire endpoints are not on one net."))
                continue
            }
            let rule = ECADRules.rule(for: net, board: board)
            guard rule.traceWidth > 0, rule.viaDiameter > rule.viaDrill, rule.viaDrill > 0 else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "Invalid net class dimensions."))
                continue
            }
            guard (rule.viaDiameter - rule.viaDrill)/2 >= board.minAnnularRing - epsilon else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to,
                                      reason: "Net class via annular ring is below the board minimum."))
                continue
            }
            guard let startPad = padTarget(airwire.from), let endPad = padTarget(airwire.to) else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "Missing placed footprint or pad mapping."))
                continue
            }
            // Skip connections that previous routes already joined physically.
            if CopperConnectivity.connectedPins(document: working, netByPin: netByPin, from: airwire.from).contains(airwire.to) {
                skipped += 1; continue
            }
            if startPad.layers.isEmpty || endPad.layers.isEmpty {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "Pad is not on a copper layer."))
                continue
            }
            guard let startCell = cellIndex(startPad.center), let endCell = cellIndex(endPad.center) else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "Pad lies outside the routing grid."))
                continue
            }

            let shapes = CopperIndex.shapes(document: working, snapshot: snapshot)
            let copperIndex = CopperIndex(shapes)
            let traceRadius = rule.traceWidth / 2, viaRadius = rule.viaDiameter / 2
            var blocked = [Bool](repeating: false, count: layers.count * plane)
            var viaBlocked = [Bool](repeating: false, count: plane)
            for cellIdx in 0..<plane {
                let edge = edgeDistance[cellIdx]
                if edge < 0 || edge < traceRadius + rule.clearance - epsilon {
                    for layer in layers.indices { blocked[layer * plane + cellIdx] = true }
                }
                if edge < 0 || edge < viaRadius + rule.clearance - epsilon { viaBlocked[cellIdx] = true }
            }
            for shape in shapes where shape.net != net {
                guard let shapeLayer = layerIndex[shape.layer] else { continue }
                let spacing = max(rule.clearance, ECADRules.rule(for: shape.net, board: board).clearance)
                let sb = ECADBox(shape.points, margin: shape.radius)
                let traceReach = spacing + traceRadius, viaReach = spacing + viaRadius
                let xr = range(lo: sb.minX - viaReach, hi: sb.maxX + viaReach, origin: origin.x, count: cols)
                let yr = range(lo: sb.minY - viaReach, hi: sb.maxY + viaReach, origin: origin.y, count: rows)
                guard let xr, let yr else { continue }
                let layerBase = shapeLayer * plane
                for iy in yr {
                    for ix in xr {
                        let cellIdx = iy * cols + ix
                        let p = center(cellIdx)
                        let dot = CopperGeometry(net: "", layer: shape.layer, owner: shape.owner, kind: "cell",
                                                 points: [p], radius: 0, polygon: false)
                        let gap = dot.gap(to: shape)
                        if gap < traceReach - epsilon { blocked[layerBase + cellIdx] = true }
                        if gap < viaReach - epsilon { viaBlocked[cellIdx] = true }
                    }
                }
            }
            // Through vias must also keep hole-to-hole spacing from existing drills.
            if board.holeClearance > 0 {
                let viaDrillRadius = rule.viaDrill / 2
                for drill in ECADDrills.all(in: working) {
                    let drillRadius = drill.diameter / 2
                    let reach = viaDrillRadius + drillRadius + board.holeClearance
                    let xr = range(lo: drill.center.x - reach, hi: drill.center.x + reach, origin: origin.x, count: cols)
                    let yr = range(lo: drill.center.y - reach, hi: drill.center.y + reach, origin: origin.y, count: rows)
                    guard let xr, let yr else { continue }
                    for iy in yr {
                        for ix in xr {
                            let cellIdx = iy * cols + ix
                            if ECADGeometry.distance(center(cellIdx), drill.center) - viaDrillRadius - drillRadius <
                                board.holeClearance - epsilon {
                                viaBlocked[cellIdx] = true
                            }
                        }
                    }
                }
            }
            // Connector segments join exact pad centers to free grid cells.
            let connectorMargin = max(rule.clearance, maxClearance)
            func connectorClear(_ from: ECADPoint, _ to: ECADPoint, _ layer: PCBLayer) -> Bool {
                let edgeMargin = traceRadius + rule.clearance
                guard ECADGeometry.inside(from, outline), ECADGeometry.inside(to, outline) else { return false }
                for i in outline.indices {
                    let a = outline[i], b = outline[(i + 1) % outline.count]
                    if ECADGeometry.segment(from, to, a, b) < edgeMargin - epsilon { return false }
                }
                let segment = CopperGeometry(net: net, layer: layer, owner: UUID(), kind: "trace",
                                             points: [from, to], radius: traceRadius, polygon: false)
                let query = ECADBox([from, to], margin: traceRadius + connectorMargin + 0.001)
                return !copperIndex.query(query, layer: layer).contains { shape in
                    guard shape.net != net else { return false }
                    return shape.gap(to: segment) < max(rule.clearance, ECADRules.rule(for: shape.net, board: board).clearance) - epsilon
                }
            }
            func candidates(around pad: PadTarget, cell: Int, layers allowed: [PCBLayer]) -> [(state: Int, distance: Double)] {
                let cx = cell % cols, cy = cell / cols
                var result: [(Int, Double)] = []
                for dy in -2...2 {
                    for dx in -2...2 {
                        let ix = cx + dx, iy = cy + dy
                        guard ix >= 0, iy >= 0, ix < cols, iy < rows else { continue }
                        let idx = iy * cols + ix, p = center(idx)
                        guard ECADGeometry.inside(p, outline) else { continue }
                        for layer in allowed {
                            guard let li = layerIndex[layer], !blocked[li * plane + idx] else { continue }
                            guard connectorClear(pad.center, p, layer) else { continue }
                            result.append((li * plane + idx, ECADGeometry.distance(pad.center, p)))
                        }
                    }
                }
                return result
            }
            let startCandidates = candidates(around: startPad, cell: startCell, layers: startPad.layers)
            guard !startCandidates.isEmpty else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "No free grid cell at the start pad."))
                continue
            }
            var goals: [Int: Double] = [:]
            for candidate in candidates(around: endPad, cell: endCell, layers: endPad.layers) {
                if let existing = goals[candidate.state], existing <= candidate.distance { continue }
                goals[candidate.state] = candidate.distance
            }
            guard !goals.isEmpty else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "No free grid cell at the target pad."))
                continue
            }

            let endPoint = endPad.center
            func heuristic(_ idx: Int) -> Double {
                let ix = idx % cols, iy = idx / cols
                let cx = origin.x + (Double(ix) + 0.5) * cell, cy = origin.y + (Double(iy) + 0.5) * cell
                let dx = abs(cx - endPoint.x), dy = abs(cy - endPoint.y)
                return dx > dy ? (dx - dy) + dy * 1.4142135623730951 : (dy - dx) + dx * 1.4142135623730951
            }
            let stateCount = layers.count * plane
            var gScore = [Double](repeating: .infinity, count: stateCount)
            var previous = [Int32](repeating: -1, count: stateCount)
            var heap = MinHeap()
            for candidate in startCandidates {
                if candidate.distance < gScore[candidate.state] {
                    gScore[candidate.state] = candidate.distance
                    let idx = candidate.state % plane
                    heap.push(.init(f: candidate.distance + heuristic(idx), g: candidate.distance, state: candidate.state))
                }
            }
            var bestTotal = Double.infinity, bestGoal: Int?
            let diagonal = cell * 1.4142135623730951
            while let current = heap.pop() {
                if Task.isCancelled { break }
                if current.g > gScore[current.state] + 1e-9 { continue }
                if current.f >= bestTotal - 1e-9 { break }
                let li = current.state / plane, idx = current.state % plane
                if let extra = goals[current.state] {
                    let total = current.g + extra
                    if total < bestTotal { bestTotal = total; bestGoal = current.state }
                }
                let ix = idx % cols, iy = idx / cols
                let base = li * plane
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                    let nx = ix + dx, ny = iy + dy
                    guard nx >= 0, ny >= 0, nx < cols, ny < rows else { continue }
                    let nidx = ny * cols + nx
                    guard !blocked[base + nidx] else { continue }
                    if dx != 0 && dy != 0 {
                        guard !blocked[base + iy * cols + nx], !blocked[base + ny * cols + ix] else { continue }
                    }
                    let step = dx != 0 && dy != 0 ? diagonal : cell
                    let ng = current.g + step
                    let next = base + nidx
                    if ng + 1e-9 < gScore[next] {
                        gScore[next] = ng; previous[next] = Int32(current.state)
                        heap.push(.init(f: ng + heuristic(nidx), g: ng, state: next))
                    }
                }
                if !viaBlocked[idx] && layers.count > 1 {
                    let viaStep = max(1, options.viaCost) * cell
                    for other in layers.indices where other != li {
                        let next = other * plane + idx
                        guard !blocked[next] else { continue }
                        let ng = current.g + viaStep
                        if ng + 1e-9 < gScore[next] {
                            gScore[next] = ng; previous[next] = Int32(current.state)
                            heap.push(.init(f: ng + heuristic(idx), g: ng, state: next))
                        }
                    }
                }
            }
            guard let goal = bestGoal else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "No clearance-safe path found."))
                continue
            }
            var states: [Int] = []
            var cursor = goal
            while cursor >= 0 {
                states.append(cursor)
                cursor = Int(previous[cursor])
            }
            states.reverse()
            var runs: [(layer: PCBLayer, centers: [ECADPoint])] = []
            for state in states {
                let layer = layers[state / plane], p = center(state % plane)
                if runs.last?.layer == layer { runs[runs.count - 1].centers.append(p) }
                else { runs.append((layer, [p])) }
            }
            var newTraces: [ECADTrace] = [], newVias: [ECADVia] = [], length = 0.0
            for (ri, run) in runs.enumerated() {
                guard let first = run.centers.first, let last = run.centers.last else { continue }
                var points = run.centers
                points.insert(ri == 0 ? startPad.center : first, at: 0)
                points.append(ri == runs.count - 1 ? endPoint : last)
                points = ECADRouter.simplify(points)
                let runLength = zip(points, points.dropFirst()).reduce(0) { $0 + ECADGeometry.distance($1.0, $1.1) }
                if points.count >= 2, runLength > 0.000001 {
                    length += runLength
                    newTraces.append(.init(anchor: airwire.from, layer: run.layer, width: rule.traceWidth, points: points,
                                           connectedPins: ri == runs.count - 1 ? [airwire.to] : []))
                }
                if ri < runs.count - 1 {
                    newVias.append(.init(anchor: airwire.from, position: last, diameter: rule.viaDiameter, drill: rule.viaDrill))
                }
            }
            guard !newTraces.isEmpty || !newVias.isEmpty else {
                failures.append(.init(net: net, from: airwire.from, to: airwire.to, reason: "Route collapsed to zero length."))
                continue
            }
            working.traces.append(contentsOf: newTraces)
            working.vias.append(contentsOf: newVias)
            routed += 1; addedTraces += newTraces.count; addedVias += newVias.count; addedLength += length
        }
        return ECADAutorouteResult(document: working, routed: routed, skipped: skipped, failures: failures,
                                   addedTraces: addedTraces, addedVias: addedVias, addedLength: addedLength)
    }
}
