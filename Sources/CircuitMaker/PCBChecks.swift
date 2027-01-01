import Foundation

struct CopperShape {
    var net: String
    var layer: CopperLayer
    var label: String
    var link: String?
    var a: PCBPoint
    var b: PCBPoint
    var radius: Double = 0
    var polygon: [PCBPoint] = []
    var edges: [(PCBPoint, PCBPoint)] {
        guard !polygon.isEmpty else { return [(a,b)] }
        return polygon.indices.map { (polygon[$0], polygon[($0+1) % polygon.count]) }
    }
}
enum PCBGeometry {
    static func distance(_ a: PCBPoint, _ b: PCBPoint) -> Double { hypot(a.x-b.x, a.y-b.y) }
    static func pointSegment(_ p: PCBPoint, _ a: PCBPoint, _ b: PCBPoint) -> Double {
        let dx = b.x-a.x, dy = b.y-a.y, d = dx*dx+dy*dy
        let t = d == 0 ? 0 : max(0, min(1, ((p.x-a.x)*dx+(p.y-a.y)*dy)/d))
        return distance(p, PCBPoint(a.x+t*dx, a.y+t*dy))
    }
    static func cross(_ a: PCBPoint, _ b: PCBPoint, _ c: PCBPoint) -> Double {
        (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    }
    static func segment(_ a: PCBPoint, _ b: PCBPoint, _ c: PCBPoint, _ d: PCBPoint) -> Double {
        let u = cross(a,b,c), v = cross(a,b,d), w = cross(c,d,a), z = cross(c,d,b)
        if u*v < 0 && w*z < 0 { return 0 }
        return min(pointSegment(a,c,d), pointSegment(b,c,d), pointSegment(c,a,b), pointSegment(d,a,b))
    }
    static func inside(_ p: PCBPoint, _ polygon: [PCBPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var result = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i+1) % polygon.count]
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { result.toggle() }
        }
        return result
    }
    static func gap(_ a: CopperShape, _ b: CopperShape) -> Double {
        if (!a.polygon.isEmpty && (inside(b.a,a.polygon) || b.polygon.contains(where: { inside($0,a.polygon) }))) ||
            (!b.polygon.isEmpty && (inside(a.a,b.polygon) || a.polygon.contains(where: { inside($0,b.polygon) }))) { return 0 }
        var d = Double.infinity
        for (p,q) in a.edges { for (r,s) in b.edges { d = min(d, segment(p,q,r,s)) } }
        return d - a.radius - b.radius
    }
    static func padPolygon(_ pad: PCBPad, footprint: PCBFootprint) -> [PCBPoint] {
        let center = footprint.world(pad.position)
        let w = pad.width/2, h = pad.height/2
        let points: [PCBPoint]
        if pad.shape == "oval" || pad.shape == "roundrect" {
            let r = pad.shape == "oval" ? min(w,h) : min(w,h)*0.5
            let corners = [(w-r,-h+r,-Double.pi/2), (w-r,h-r,0.0),
                           (-w+r,h-r,Double.pi/2), (-w+r,-h+r,Double.pi)]
            points = corners.flatMap { x, y, start in
                (0...5).map { step in
                    let a = start + Double(step)*Double.pi/10
                    return PCBPoint(x + r*cos(a), y + r*sin(a))
                }
            }
        } else {
            points = [PCBPoint(-w,-h), PCBPoint(w,-h), PCBPoint(w,h), PCBPoint(-w,h)]
        }
        return points.map {
            let r = $0.rotated(pad.angle + footprint.rotation)
            return PCBPoint(center.x+r.x, center.y+r.y)
        }
    }
    static func copper(_ board: PCBLayout, nets: SchematicNets) -> [CopperShape] {
        var shapes: [CopperShape] = []
        for f in board.footprints where f.placed {
            for (i,pad) in f.pads.enumerated() {
                let terminal = f.id + ":" + pad.number
                let net = pad.unconnected == true ? "NC:" + f.id + ":" + String(i) :
                    nets.byTerminal[terminal] ?? "unmapped:" + terminal
                let center = f.world(pad.position)
                let layers: [CopperLayer] = (pad.drill ?? 0) > 0 ? CopperLayer.allCases : [.top]
                for layer in layers {
                    var shape = CopperShape(net: net, layer: layer, label: f.name + " pad " + pad.number,
                        link: f.id + "-pad-" + (f.internalConnections == true && pad.unconnected != true ? pad.number : String(i)),
                        a: center, b: center)
                    if pad.shape == "circle" && abs(pad.width-pad.height) < 0.001 { shape.radius = pad.width/2 }
                    else { shape.polygon = padPolygon(pad, footprint: f) }
                    shapes.append(shape)
                }
            }
        }
        for trace in board.traces {
            guard let net = nets.byTerminal[trace.terminal] else { continue }
            for (a,b) in zip(trace.points, trace.points.dropFirst()) {
                shapes.append(CopperShape(net: net, layer: trace.layer, label: "Trace", link: nil,
                                          a: a, b: b, radius: trace.width/2))
            }
        }
        for via in board.vias {
            guard let net = nets.byTerminal[via.terminal] else { continue }
            for layer in CopperLayer.allCases {
                shapes.append(CopperShape(net: net, layer: layer, label: "Via", link: via.id,
                                          a: via.point, b: via.point, radius: via.diameter/2))
            }
        }
        return shapes
    }
    static func check(_ board: PCBLayout, circuit: Circuit) -> [String] {
        let nets = SchematicNets(circuit)
        var issues: [String] = []
        for f in board.footprints {
            if !f.placed { issues.append(f.name + " is unplaced."); continue }
            if f.needsReview { issues.append(f.name + " uses a generic footprint. Verify its dimensions.") }
            let expected = Set(circuit.parts.first(where: { $0.id == f.id })?.pins ?? [])
            if !expected.isSubset(of: Set(f.pads.map(\.number))) { issues.append(f.name + " has unmapped pins.") }
            if !Set(f.pads.filter { $0.unconnected != true }.map(\.number)).isSubset(of: expected) {
                issues.append(f.name + " has pads without schematic pins.")
            }
            if f.pads.contains(where: { $0.width <= 0 || $0.height <= 0 || ($0.drill ?? 0) < 0 }) {
                issues.append(f.name + " has invalid pad dimensions.")
            }
            for pad in f.pads {
                if let drill = pad.drill, drill > 0, (min(pad.width,pad.height)-drill)/2 < 0.15 {
                    issues.append(f.name + " pad " + pad.number + " has less than 0.15 mm annular ring.")
                }
            }
            for hole in f.holes ?? [] where hole.drillOnBoard && hole.diameter <= 0 {
                issues.append(f.name + " has an invalid mounting hole.")
            }
        }
        for trace in board.traces where trace.width < 0.1 { issues.append("A trace is narrower than 0.1 mm.") }
        for via in board.vias where (via.diameter-via.drill)/2 < 0.15 || via.drill <= 0 {
            issues.append("A via has an invalid drill or annular ring.")
        }
        let shapes = copper(board, nets: nets)
        guard shapes.count < 3000 else { return issues + ["Board exceeds the 3,000 copper item check limit."] }
        var parent = Array(shapes.indices)
        func root(_ n: Int) -> Int {
            var i = n
            while parent[i] != i { i = parent[i] }
            return i
        }
        func join(_ a: Int, _ b: Int) { let x = root(a), y = root(b); if x != y { parent[y] = x } }
        var seen = Set<String>()
        func note(_ s: String) { if seen.insert(s).inserted && issues.count < 200 { issues.append(s) } }
        for i in shapes.indices {
            let a = shapes[i]
            let points = a.polygon.isEmpty ? [a.a,a.b] : a.polygon
            if points.contains(where: { $0.x-a.radius < board.clearance || $0.y-a.radius < board.clearance ||
                $0.x+a.radius > board.width-board.clearance || $0.y+a.radius > board.height-board.clearance }) {
                note(a.label + " is too close to the board outline.")
            }
            if i == 0 { continue }
            for j in 0..<i {
                let b = shapes[j]
                if let link = a.link, link == b.link { join(i,j); continue }
                guard a.layer == b.layer else { continue }
                let d = gap(a,b)
                if a.net == b.net {
                    if d <= 0.001 { join(i,j) }
                } else if d < board.clearance - 0.001 {
                    note("\(a.layer.rawValue) clearance: \(a.label) and \(b.label) (\(String(format: "%.2f", max(0,d))) mm).")
                }
            }
        }
        for f in board.footprints where f.placed {
            for hole in f.holes ?? [] where hole.drillOnBoard {
                let p = f.world(hole.position)
                let shape = CopperShape(net: "", layer: .top, label: f.name + " mounting hole",
                                        link: nil, a: p, b: p, radius: hole.diameter/2)
                if p.x-hole.diameter/2 < board.clearance || p.y-hole.diameter/2 < board.clearance ||
                    p.x+hole.diameter/2 > board.width-board.clearance || p.y+hole.diameter/2 > board.height-board.clearance {
                    note(f.name + " mounting hole is too close to the board outline.")
                }
                if shapes.contains(where: { gap(shape,$0) < board.clearance }) {
                    note(f.name + " mounting hole is too close to copper.")
                }
            }
        }
        var groups: [String: Set<Int>] = [:]
        for i in shapes.indices where shapes[i].link?.contains("-pad-") == true {
            groups[shapes[i].net, default: []].insert(root(i))
        }
        for (net, group) in groups.sorted(by: { $0.key < $1.key }) where group.count > 1 {
            note("Unrouted net \(net): \(group.count) disconnected groups.")
        }
        return issues
    }
}
