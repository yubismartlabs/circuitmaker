import Foundation

public enum ECADBoardChecks {
    public static func check(_ snapshot: ECADSnapshot) -> [ECADBoardIssue] {
        let d = snapshot.document, board = d.board
        let shapes = CopperIndex.shapes(document: d,snapshot: snapshot), index = CopperIndex(shapes)
        var issues: [ECADBoardIssue] = []
        func mm(_ value: Double) -> String { String(format: "%.2f", value) }
        func add(_ id: String, _ message: String, _ point: ECADPoint?, _ layer: PCBLayer?,
                 _ kind: ECADBoardIssueKind = .other) {
            if issues.count < 300 { issues.append(.init(id: id,message: message,position: point,layer: layer,kind: kind)) }
        }
        var rules: [String: ECADNetRule] = [:]
        func rule(_ net: String) -> ECADNetRule {
            if let cached = rules[net] { return cached }
            let resolved = ECADRules.rule(for: net,board: board)
            rules[net] = resolved
            return resolved
        }
        let maxClearance = ECADRules.maximumClearance(board)
        var netByPin: [PinReference:String] = [:]
        for (name,net) in snapshot.nets { for pin in net.pins { netByPin[pin] = name } }
        for c in d.components where c.footprint.needsReview && d.placements[c.id] != nil {
            add("review:" + c.id.uuidString,"Verify the generic footprint for \(c.designator).",
                d.placements[c.id]?.position,nil,.footprintReview)
        }
        // Courtyard clearance and overlap between placed components.
        let courtyards: [(component: ECADComponent, polygon: [ECADPoint])] = d.components.compactMap { c in
            guard let placement = d.placements[c.id], let b = c.footprint.courtyard,
                  b.width > 0, b.height > 0 else { return nil }
            return (c, ECADGeometry.courtyardPolygon(b, placement: placement))
        }
        for i in courtyards.indices {
            for j in (i+1)..<courtyards.count {
                let gap = ECADGeometry.convexGap(courtyards[i].polygon, courtyards[j].polygon)
                guard gap < board.courtyardClearance - 0.000001 else { continue }
                let a = courtyards[i].component, b = courtyards[j].component
                let boxA = ECADBox(courtyards[i].polygon), boxB = ECADBox(courtyards[j].polygon)
                let point = ECADPoint(x: (boxA.minX+boxA.maxX+boxB.minX+boxB.maxX)/4,
                                      y: (boxA.minY+boxA.maxY+boxB.minY+boxB.maxY)/4)
                let id = a.id.uuidString < b.id.uuidString
                    ? "courtyard:\(a.id.uuidString):\(b.id.uuidString)"
                    : "courtyard:\(b.id.uuidString):\(a.id.uuidString)"
                let message: String
                if gap < -0.000001 {
                    var text = "Courtyard overlap between \(a.designator) and \(b.designator) (\(mm(-gap)) mm)."
                    if board.courtyardClearance > 0 { text += " \(mm(board.courtyardClearance)) mm clearance required." }
                    message = text
                } else {
                    message = "Courtyard clearance \(mm(max(0, gap))) mm between \(a.designator) and \(b.designator); \(mm(board.courtyardClearance)) mm required."
                }
                add(id, message, point, nil, .courtyard)
            }
        }
        // Annular ring on plated pads and vias.
        for c in d.components {
            guard let placement = d.placements[c.id] else { continue }
            for (padIndex, pad) in c.footprint.pads.enumerated() {
                guard let drill = pad.drillDiameter, drill > 0 else { continue }
                let ring = (min(pad.size.width, pad.size.height) - drill)/2
                if ring < board.minAnnularRing - 0.000001 {
                    let layer: PCBLayer = placement.bottom ? .bottomCopper : .topCopper
                    add("padring:\(c.id.uuidString):\(padIndex)",
                        "\(c.designator) pad \(pad.padNumber) annular ring \(mm(ring)) mm is below the \(mm(board.minAnnularRing)) mm minimum.",
                        placement.world(pad.position), layer, .annularRing)
                }
            }
        }
        for v in d.vias {
            let ring = (v.diameter - v.drill)/2
            if ring < board.minAnnularRing - 0.000001 {
                add("via:" + v.id.uuidString,
                    "Via annular ring \(mm(ring)) mm is below the \(mm(board.minAnnularRing)) mm minimum.",
                    v.position, nil, .annularRing)
            }
        }
        // Edge-to-edge spacing between every drilled hole on the board.
        let drills = ECADDrills.all(in: d)
        for i in drills.indices {
            for j in (i+1)..<drills.count {
                let a = drills[i], b = drills[j]
                let gap = ECADGeometry.distance(a.center, b.center) - a.diameter/2 - b.diameter/2
                guard gap < board.holeClearance - 0.000001 else { continue }
                let point = ECADPoint(x: (a.center.x+b.center.x)/2, y: (a.center.y+b.center.y)/2)
                let message: String
                if gap < -0.000001 {
                    message = "Holes overlap between \(a.label) and \(b.label) (\(mm(-gap)) mm); \(mm(board.holeClearance)) mm clearance required."
                } else {
                    message = "Hole clearance \(mm(max(0, gap))) mm between \(a.label) and \(b.label); \(mm(board.holeClearance)) mm required."
                }
                add("hole:\(i):\(j)", message, point, nil, .holeSpacing)
            }
        }
        for (i,s) in shapes.enumerated() {
            if Task<Never,Never>.isCancelled { return [] }
            let edges = board.outline.indices.map { (board.outline[$0],board.outline[($0+1)%board.outline.count]) }
            let edgeClearance = rule(s.net).clearance
            let tooClose = s.points.contains { !ECADGeometry.inside($0,board.outline) } ||
                s.edges.contains { a,b in edges.contains { ECADGeometry.segment(a,b,$0.0,$0.1) < s.radius+edgeClearance-0.000001 } }
            if tooClose {
                let clause = rule(s.net).netClassID == nil ? "" : " (class \(rule(s.net).className))"
                add("edge:\(i)","\(s.kind.capitalized) is too close to the board edge\(clause).",s.points.first,s.layer,.edge)
            }
            let box = ECADBox(s.points,margin: s.radius+maxClearance)
            for j in index.queryIndices(box,layer: s.layer) where j < i {
                let other = shapes[j]
                guard s.net != other.net else { continue }
                let gap = s.gap(to: other)
                let required = max(edgeClearance,rule(other.net).clearance)
                if gap < required-0.000001 {
                    add("clearance:\(j):\(i)","\(s.layer.rawValue) clearance \(String(format: "%.2f", max(0,gap))) mm between \(s.net) and \(other.net); \(String(format: "%.2f", required)) mm required.",
                        s.points.first,s.layer,.clearance)
                }
            }
        }
        for trace in d.traces {
            guard let net = netByPin[trace.anchor] else { continue }
            let resolved = rule(net)
            if let minimum = resolved.minTraceWidth, trace.width < minimum-0.000001 {
                add("width:" + trace.id.uuidString,
                    "\(net) track width \(String(format: "%.2f", trace.width)) mm is below the \(String(format: "%.2f", minimum)) mm minimum for class \(resolved.className).",
                    trace.points.first,trace.layer,.width)
            }
        }
        // Copper keepout regions forbid every copper shape on their layer.
        for keepout in d.keepouts where keepout.boundary.count >= 3 {
            let box = ECADBox(keepout.boundary)
            let edges = keepout.boundary.indices.map {
                (keepout.boundary[$0], keepout.boundary[($0 + 1) % keepout.boundary.count])
            }
            for (i, shape) in shapes.enumerated() where shape.layer == keepout.layer && shape.kind != "hole" {
                guard shape.box.intersects(box),
                      copper(shape, intersects: keepout.boundary, edges: edges) else { continue }
                let point = shape.points.first(where: { ECADGeometry.inside($0, keepout.boundary) }) ?? shape.points.first
                add("keepout:\(keepout.id.uuidString):\(i)",
                    "\(shape.kind.capitalized) on \(keepout.layer.rawValue) violates a keepout region.",
                    point, keepout.layer, .keepout)
            }
        }
        for (i,a) in snapshot.airwires.enumerated() where a.start != nil && a.end != nil {
            add("unrouted:\(i)","Unrouted connection.",a.start,nil,.unrouted)
        }
        for warning in snapshot.warnings where warning.contains("Trace ") {
            add("model:" + warning,warning,nil,nil,.model)
        }
        return issues
    }

    private static func copper(_ shape: CopperGeometry, intersects polygon: [ECADPoint],
                               edges: [(ECADPoint, ECADPoint)]) -> Bool {
        if shape.polygon {
            if shape.points.contains(where: { ECADGeometry.inside($0, polygon) }) { return true }
            if polygon.contains(where: { ECADGeometry.inside($0, shape.points) }) { return true }
        } else {
            if shape.points.contains(where: { ECADGeometry.inside($0, polygon) }) { return true }
            if let center = shape.points.first, shape.points.count == 1,
               polygon.contains(where: { ECADGeometry.distance($0, center) <= shape.radius + 0.000001 }) {
                return true
            }
        }
        for (a, b) in shape.edges {
            for (c, e) in edges {
                if ECADGeometry.segment(a, b, c, e) <= shape.radius + 0.000001 { return true }
            }
        }
        return false
    }

    /// Plain-text design-rule report suitable for pasting into an issue tracker.
    public static func report(_ issues: [ECADBoardIssue]) -> String {
        if issues.isEmpty { return "Design rule checks: no issues." }
        let errors = issues.filter { $0.severity == .error }.count
        let warnings = issues.count - errors
        var header = "Design rule checks: \(issues.count) issue\(issues.count == 1 ? "" : "s")"
        if errors > 0 && warnings > 0 {
            header += " (\(errors) error\(errors == 1 ? "" : "s"), \(warnings) warning\(warnings == 1 ? "" : "s"))"
        }
        var lines = [header]
        for issue in issues {
            var detail: [String] = []
            if let layer = issue.layer { detail.append(layer.rawValue) }
            if let p = issue.position { detail.append(String(format: "%.2f, %.2f mm", p.x, p.y)) }
            let suffix = detail.isEmpty ? "" : " (" + detail.joined(separator: ", ") + ")"
            lines.append("- [\(issue.kind.rawValue)] \(issue.message)\(suffix)")
        }
        return lines.joined(separator: "\n")
    }
}

public struct ECADPourSpan: Sendable {
    public var x: Double, y: Double, width: Double, height: Double
}
public enum ECADPourEngine {
    /// Preview fill uses conservative square cells and removes islands without a connection.
    /// It is suitable for interactive display. Manufacturing requires exact polygon clipping.
    public static func fill(_ pour: ECADPour, snapshot: ECADSnapshot) -> [ECADPourSpan] {
        guard let net = ECADRouter.net(for: pour.anchor,in: snapshot), pour.boundary.count >= 3 else { return [] }
        let d = snapshot.document, box = ECADBox(pour.boundary)
        let width = box.maxX-box.minX, height = box.maxY-box.minY
        guard width.isFinite, height.isFinite, width > 0, height > 0, width <= 2000, height <= 2000 else { return [] }
        let step = max(0.25,sqrt(width*height/60_000))
        let cols = Int(ceil(width/step)), rows = Int(ceil(height/step))
        guard cols > 0, rows > 0, cols*rows <= 100_000 else { return [] }
        let shapes = CopperIndex.shapes(document: d,snapshot: snapshot), index = CopperIndex(shapes)
        var netByPin: [PinReference:String] = [:]
        for n in snapshot.nets.values { for p in n.pins { netByPin[p] = n.name } }
        let candidates = shapes.filter { s in
            guard s.layer == pour.layer, s.net == net, let _ = s.pin else { return false }
            let b = s.box
            return ECADGeometry.inside(.init(x: (b.minX+b.maxX)/2,y: (b.minY+b.maxY)/2),pour.boundary)
        }.compactMap(\.pin).sorted()
        guard let seed = candidates.contains(pour.anchor) ? pour.anchor : candidates.first else { return [] }
        let connectedPins = CopperConnectivity.connectedPins(document: d,netByPin: netByPin,from: seed)
        let higherPours = d.pours.filter { other in
            guard other.id != pour.id, other.layer == pour.layer, netByPin[other.anchor] != net else { return false }
            let a = other.priority ?? 0, b = pour.priority ?? 0
            return a > b || (a == b && other.id.uuidString < pour.id.uuidString)
        }
        let pourRule = ECADRules.rule(for: net, board: d.board)
        let clearance = max(pour.clearance, pourRule.clearance), radius = step * sqrt(2)/2
        let maxClearance = ECADRules.maximumClearance(d.board)
        var allowed = Array(repeating: false,count: rows*cols), seeds: [Int] = []
        let outline = d.board.outline
        func point(_ col: Int, _ row: Int) -> ECADPoint {
            .init(x: box.minX+(Double(col)+0.5)*step,y: box.minY+(Double(row)+0.5)*step)
        }
        for row in 0..<rows {
            if Task<Never,Never>.isCancelled { return [] }
            for col in 0..<cols {
            let p = point(col,row), cell = row*cols+col
            guard ECADGeometry.inside(p,pour.boundary), ECADGeometry.inside(p,outline) else { continue }
            func edgeDistance(_ poly: [ECADPoint]) -> Double {
                poly.indices.map { ECADGeometry.pointSegment(p,poly[$0],poly[($0+1)%poly.count]) }.min() ?? 0
            }
            guard edgeDistance(pour.boundary) >= radius, edgeDistance(outline) >= pourRule.clearance+radius else { continue }
            if higherPours.contains(where: { other in
                let otherNet = netByPin[other.anchor]
                let spacing = max(clearance, other.clearance, ECADRules.rule(for: otherNet, board: d.board).clearance)
                return ECADGeometry.inside(p,other.boundary) ||
                    other.boundary.indices.contains {
                        ECADGeometry.pointSegment(p,other.boundary[$0],other.boundary[($0+1)%other.boundary.count]) <
                            spacing+radius
                    }
            }) { continue }
            let near = index.query(ECADBox([p],margin: maxClearance+radius+1),layer: pour.layer)
            let dot = CopperGeometry(net: net,layer: pour.layer,owner: pour.id,kind: "cell",points: [p],radius: radius,polygon: false)
            if near.contains(where: { $0.net != net &&
                dot.gap(to: $0) < max(clearance, ECADRules.rule(for: $0.net, board: d.board).clearance) - 0.000001 }) { continue }
            if pour.thermalRelief {
                let blocked = near.contains { s in
                    guard s.net == net, s.kind == "pad", dot.gap(to: s) < clearance else { return false }
                    let b = s.box, cx = (b.minX+b.maxX)/2, cy = (b.minY+b.maxY)/2
                    return abs(p.x-cx) > max(0.2,step/2) && abs(p.y-cy) > max(0.2,step/2) &&
                        !s.polygonContains(p)
                }
                if blocked { continue }
            }
            allowed[cell] = true
            if near.contains(where: {
                $0.net == net && dot.gap(to: $0) <= 0 &&
                $0.pin.map(connectedPins.contains) == true
            }) { seeds.append(cell) }
        } }
        var connected = Array(repeating: false,count: allowed.count), queue = seeds
        for i in seeds { connected[i] = true }
        var cursor = 0
        while cursor < queue.count {
            let i = queue[cursor]; cursor += 1
            let x = i%cols, y = i/cols
            for j in [x > 0 ? i-1 : -1,x+1 < cols ? i+1 : -1,y > 0 ? i-cols : -1,y+1 < rows ? i+cols : -1]
                where j >= 0 && allowed[j] && !connected[j] {
                connected[j] = true; queue.append(j)
            }
        }
        var spans: [ECADPourSpan] = []
        for row in 0..<rows {
            var start: Int?
            for col in 0...cols {
                let on = col < cols && connected[row*cols+col]
                if on && start == nil { start = col }
                if !on, let a = start {
                    spans.append(.init(x: box.minX+Double(a)*step,y: box.minY+Double(row)*step,
                                       width: Double(col-a)*step,height: step))
                    start = nil
                }
            }
        }
        return spans
    }
}
private extension CopperGeometry {
    func polygonContains(_ p: ECADPoint) -> Bool { polygon && ECADGeometry.inside(p,points) }
}
