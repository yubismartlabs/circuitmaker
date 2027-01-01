import Foundation

public struct ECADBox: Sendable {
    public var minX: Double, minY: Double, maxX: Double, maxY: Double
    public init(_ points: [ECADPoint], margin: Double = 0) {
        minX = (points.map(\.x).min() ?? 0)-margin; maxX = (points.map(\.x).max() ?? 0)+margin
        minY = (points.map(\.y).min() ?? 0)-margin; maxY = (points.map(\.y).max() ?? 0)+margin
    }
    public func intersects(_ b: ECADBox) -> Bool {
        minX <= b.maxX && maxX >= b.minX && minY <= b.maxY && maxY >= b.minY
    }
}
public enum ECADGeometry {
    public static func distance(_ a: ECADPoint, _ b: ECADPoint) -> Double { hypot(a.x-b.x,a.y-b.y) }
    public static func pointSegment(_ p: ECADPoint, _ a: ECADPoint, _ b: ECADPoint) -> Double {
        let x = b.x-a.x, y = b.y-a.y, d = x*x+y*y
        let t = d == 0 ? 0 : max(0,min(1,((p.x-a.x)*x+(p.y-a.y)*y)/d))
        return distance(p,.init(x: a.x+t*x,y: a.y+t*y))
    }
    private static func cross(_ a: ECADPoint, _ b: ECADPoint, _ c: ECADPoint) -> Double {
        (b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
    }
    public static func segment(_ a: ECADPoint, _ b: ECADPoint, _ c: ECADPoint, _ d: ECADPoint) -> Double {
        if cross(a,b,c)*cross(a,b,d) < 0 && cross(c,d,a)*cross(c,d,b) < 0 { return 0 }
        return min(pointSegment(a,c,d),pointSegment(b,c,d),pointSegment(c,a,b),pointSegment(d,a,b))
    }
    public static func inside(_ p: ECADPoint, _ polygon: [ECADPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var result = false
        for i in polygon.indices {
            let a = polygon[i], b = polygon[(i+1)%polygon.count]
            if pointSegment(p,a,b) < 0.000001 { return true }
            if (a.y > p.y) != (b.y > p.y) && p.x < (b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x { result.toggle() }
        }
        return result
    }
    public static func validPolygon(_ p: [ECADPoint]) -> Bool {
        guard p.count >= 3, p.count <= 512, p.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        var area = 0.0
        for i in p.indices {
            let a = p[i], b = p[(i+1)%p.count]
            guard distance(a,b) > 0.000001 else { return false }
            area += a.x*b.y-b.x*a.y
            for j in (i+1)..<p.count where j != i+1 && !(i == 0 && j == p.count-1) {
                if segment(a,b,p[j],p[(j+1)%p.count]) < 0.000001 { return false }
            }
        }
        return abs(area) > 0.000001
    }
    public static func padPolygon(_ pad: ECADPad, placement: PCBPlacement) -> [ECADPoint] {
        let w = pad.size.width/2, h = pad.size.height/2
        var local: [ECADPoint] = []
        if pad.shape == .circle {
            local = (0..<32).map { i in
                let a = Double(i)*2 * .pi/32
                return .init(x: w*cos(a),y: h*sin(a))
            }
        } else if pad.shape == .obround || pad.shape == .roundrect {
            let r = pad.shape == .obround ? min(w,h) : min(w,h)*0.5
            for (x,y,start) in [(w-r,-h+r,-Double.pi/2),(w-r,h-r,0.0),(-w+r,h-r,Double.pi/2),(-w+r,-h+r,Double.pi)] {
                for i in 0...7 {
                    let a = start+Double(i)*Double.pi/14
                    local.append(.init(x: x+r*cos(a),y: y+r*sin(a)))
                }
            }
        } else {
            local = [.init(x: -w,y: -h),.init(x: w,y: -h),.init(x: w,y: h),.init(x: -w,y: h)]
        }
        let a = pad.rotation * .pi/180
        return local.map {
            placement.world(.init(x: pad.position.x+$0.x*cos(a)-$0.y*sin(a),
                                  y: pad.position.y+$0.x*sin(a)+$0.y*cos(a)))
        }
    }
    /// World-space corners of a component courtyard rectangle, honoring rotation and side.
    public static func courtyardPolygon(_ bounds: ECADBounds, placement: PCBPlacement) -> [ECADPoint] {
        let x = bounds.origin.x, y = bounds.origin.y, w = bounds.width, h = bounds.height
        return [ECADPoint(x: x, y: y), ECADPoint(x: x+w, y: y),
                ECADPoint(x: x+w, y: y+h), ECADPoint(x: x, y: y+h)].map(placement.world)
    }
    /// Signed gap between two convex polygons. Negative values measure overlap, positive values
    /// are the minimum edge-to-edge distance.
    public static func convexGap(_ a: [ECADPoint], _ b: [ECADPoint]) -> Double {
        guard a.count >= 3, b.count >= 3 else { return 0 }
        var separation = -Double.infinity
        for polygon in [a, b] {
            for i in polygon.indices {
                let p = polygon[i], q = polygon[(i+1)%polygon.count]
                let ex = q.x-p.x, ey = q.y-p.y, length = hypot(ex, ey)
                guard length > 0.000000001 else { continue }
                let nx = -ey/length, ny = ex/length
                var minA = Double.infinity, maxA = -Double.infinity
                var minB = Double.infinity, maxB = -Double.infinity
                for point in a {
                    let d = point.x*nx + point.y*ny
                    minA = min(minA, d); maxA = max(maxA, d)
                }
                for point in b {
                    let d = point.x*nx + point.y*ny
                    minB = min(minB, d); maxB = max(maxB, d)
                }
                separation = max(separation, max(minB-maxA, minA-maxB))
            }
        }
        guard separation.isFinite else { return 0 }
        guard separation > 0 else { return separation }
        // Disjoint: SAT only measures axis separation, so compute the true corner-to-corner gap.
        var gap = Double.infinity
        for i in a.indices {
            for j in b.indices {
                gap = min(gap, segment(a[i], a[(i+1)%a.count], b[j], b[(j+1)%b.count]))
            }
        }
        return gap.isFinite ? gap : 0
    }
}

/// One drilled hole used by hole-spacing checks and via placement.
struct ECADDrill {
    enum Kind { case pad, via, mechanical }
    var center: ECADPoint
    var diameter: Double
    var kind: Kind
    var owner: UUID
    var label: String
}
enum ECADDrills {
    /// Placed through-hole pads, board-drilled mechanical holes and vias.
    static func all(in document: ECADDocument) -> [ECADDrill] {
        var drills: [ECADDrill] = []
        for c in document.components {
            guard let placement = document.placements[c.id] else { continue }
            for pad in c.footprint.pads {
                guard let drill = pad.drillDiameter, drill > 0 else { continue }
                drills.append(.init(center: placement.world(pad.position), diameter: drill, kind: .pad,
                                    owner: c.id, label: "\(c.designator) pad \(pad.padNumber)"))
            }
            for (index, hole) in c.footprint.holes.enumerated() where hole.drillOnBoard {
                drills.append(.init(center: placement.world(hole.position), diameter: hole.diameter, kind: .mechanical,
                                    owner: c.id, label: "\(c.designator) hole \(index+1)"))
            }
        }
        for v in document.vias {
            drills.append(.init(center: v.position, diameter: v.drill, kind: .via, owner: v.id, label: "Via"))
        }
        return drills
    }
}

struct CopperGeometry {
    var net: String
    var layer: PCBLayer
    var owner: UUID
    var kind: String
    var points: [ECADPoint]
    var radius: Double
    var polygon: Bool
    var pin: PinReference? = nil
    var box: ECADBox { ECADBox(points,margin: radius) }
    var edges: [(ECADPoint,ECADPoint)] {
        guard let first = points.first else { return [] }
        if polygon { return points.indices.map { (points[$0],points[($0+1)%points.count]) } }
        if points.count == 1 { return [(first,first)] }
        return Array(zip(points,points.dropFirst()))
    }
    func gap(to other: CopperGeometry) -> Double {
        if polygon && other.points.contains(where: { ECADGeometry.inside($0,points) }) { return -radius-other.radius }
        if other.polygon && points.contains(where: { ECADGeometry.inside($0,other.points) }) { return -radius-other.radius }
        var d = Double.infinity
        for (a,b) in edges { for (c,e) in other.edges { d = min(d,ECADGeometry.segment(a,b,c,e)) } }
        return d-radius-other.radius
    }
}

/// Uniform spatial bins keep local clearance queries independent of total board size.
struct CopperIndex {
    var shapes: [CopperGeometry]
    private var cells: [String: [Int]] = [:]
    private var oversized: [Int] = []
    private let cell = 5.0
    private func keys(_ box: ECADBox) -> [String] {
        guard [box.minX,box.maxX,box.minY,box.maxY].allSatisfy({ $0.isFinite && abs($0) < 1e8 }) else { return [] }
        let x0 = Int(floor(box.minX/cell)), x1 = Int(floor(box.maxX/cell))
        let y0 = Int(floor(box.minY/cell)), y1 = Int(floor(box.maxY/cell))
        guard x1 >= x0, y1 >= y0, x1-x0 < 1000, y1-y0 < 1000,
              (x1-x0+1)*(y1-y0+1) <= 10_000 else { return [] }
        var result: [String] = []
        for x in x0...x1 { for y in y0...y1 { result.append("\(x):\(y)") } }
        return result
    }
    init(_ shapes: [CopperGeometry]) {
        self.shapes = shapes
        for (i,s) in shapes.enumerated() {
            let bins = keys(s.box)
            if bins.isEmpty { oversized.append(i) }
            else { for key in bins { cells[key,default: []].append(i) } }
        }
    }
    func query(_ box: ECADBox, layer: PCBLayer) -> [CopperGeometry] {
        queryIndices(box,layer: layer).map { shapes[$0] }
    }
    func queryIndices(_ box: ECADBox, layer: PCBLayer) -> [Int] {
        let bins = keys(box)
        let ids = bins.isEmpty ? Set(shapes.indices) : Set(bins.flatMap { cells[$0] ?? [] } + oversized)
        return ids.sorted().compactMap { i in
            let s = shapes[i]
            return s.layer == layer && s.box.intersects(box) ? i : nil
        }
    }
    static func shapes(document d: ECADDocument, snapshot: ECADSnapshot) -> [CopperGeometry] {
        var byPin: [PinReference: String] = [:]
        for net in snapshot.nets.values { for pin in net.pins { byPin[pin] = net.name } }
        return shapes(document: d, netByPin: byPin)
    }
    static func shapes(document d: ECADDocument, netByPin byPin: [PinReference:String]) -> [CopperGeometry] {
        var shapes: [CopperGeometry] = []
        for c in d.components {
            guard let placement = d.placements[c.id] else { continue }
            for (i,hole) in c.footprint.holes.enumerated() where hole.drillOnBoard {
                for layer in d.board.copperLayers {
                    shapes.append(.init(net: "mechanical:\(c.id):\(i)",layer: layer,owner: c.id,kind: "hole",
                                        points: [placement.world(hole.position)],radius: hole.diameter/2,polygon: false))
                }
            }
            for pad in c.footprint.pads {
                let pin = c.symbol.pins.first { c.padNumbers(for: $0.pinNumber).contains(pad.padNumber) }
                let net = pin.flatMap { byPin[PinReference(c.id,$0.pinNumber)] } ?? "unmapped:\(c.id):\(pad.padNumber)"
                let surface: PCBLayer = placement.bottom ? .bottomCopper : .topCopper
                let layers = (pad.drillDiameter ?? 0) > 0 ? d.board.copperLayers : [surface]
                let points = ECADGeometry.padPolygon(pad,placement: placement)
                for layer in layers {
                    shapes.append(.init(net: net,layer: layer,owner: c.id,kind: "pad",points: points,radius: 0,
                                        polygon: true,pin: pin.map { PinReference(c.id,$0.pinNumber) }))
                }
            }
        }
        for t in d.traces {
            guard let net = byPin[t.anchor] else { continue }
            shapes.append(.init(net: net,layer: t.layer,owner: t.id,kind: "trace",points: t.points,radius: t.width/2,polygon: false))
        }
        for v in d.vias {
            guard let net = byPin[v.anchor] else { continue }
            for layer in d.board.copperLayers {
                shapes.append(.init(net: net,layer: layer,owner: v.id,kind: "via",points: [v.position],radius: v.diameter/2,polygon: false))
            }
        }
        return shapes
    }
}

/// Derives routed connectivity from touching copper, including plated pads and vias.
enum CopperConnectivity {
    static func connectedPins(document: ECADDocument, netByPin: [PinReference:String], from seed: PinReference) -> Set<PinReference> {
        var adjacency: [PinReference:Set<PinReference>] = [:]
        for (a,b) in connections(document: document,netByPin: netByPin) {
            adjacency[a,default: []].insert(b); adjacency[b,default: []].insert(a)
        }
        var found: Set<PinReference> = [seed], queue = [seed], i = 0
        while i < queue.count {
            for next in adjacency[queue[i],default: []] where found.insert(next).inserted { queue.append(next) }
            i += 1
        }
        return found
    }
    static func connections(document: ECADDocument, netByPin: [PinReference:String]) -> [(PinReference,PinReference)] {
        let shapes = CopperIndex.shapes(document: document,netByPin: netByPin), index = CopperIndex(shapes)
        guard !shapes.isEmpty else { return [] }
        var parent = Array(shapes.indices)
        func root(_ i: Int) -> Int {
            var r = i
            while parent[r] != r { r = parent[r] }
            var j = i
            while parent[j] != j { let next = parent[j]; parent[j] = r; j = next }
            return r
        }
        func join(_ a: Int, _ b: Int) { let x = root(a), y = root(b); if x != y { parent[y] = x } }
        var pinShape: [PinReference:Int] = [:], viaShape: [UUID:Int] = [:]
        for (i,s) in shapes.enumerated() {
            if let pin = s.pin {
                if let j = pinShape[pin] { join(i,j) } else { pinShape[pin] = i }
            }
            if s.kind == "via" {
                if let j = viaShape[s.owner] { join(i,j) } else { viaShape[s.owner] = i }
            }
            for j in index.queryIndices(ECADBox(s.points,margin: s.radius+0.001),layer: s.layer) where j < i {
                let other = shapes[j]
                if s.net == other.net && s.gap(to: other) <= 0.001 { join(i,j) }
            }
        }
        // Conservatively connect pads through a pour when a straight, clearance-safe
        // path exists inside the region. More complex paths remain as airwires.
        for pour in document.pours {
            guard let net = netByPin[pour.anchor] else { continue }
            let pourRule = ECADRules.rule(for: net, board: document.board)
            let maxClearance = ECADRules.maximumClearance(document.board)
            let higher = document.pours.filter { other in
                guard other.id != pour.id, other.layer == pour.layer, netByPin[other.anchor] != net else { return false }
                let a = other.priority ?? 0, b = pour.priority ?? 0
                return a > b || (a == b && other.id.uuidString < pour.id.uuidString)
            }
            let candidates = shapes.indices.filter {
                let s = shapes[$0]
                guard s.kind == "pad", s.layer == pour.layer, s.net == net, s.pin != nil else { return false }
                let b = s.box
                return ECADGeometry.inside(.init(x: (b.minX+b.maxX)/2,y: (b.minY+b.maxY)/2),pour.boundary)
            }
            guard candidates.count <= 512 else { continue }
            func center(_ i: Int) -> ECADPoint {
                let b = shapes[i].box
                return .init(x: (b.minX+b.maxX)/2,y: (b.minY+b.maxY)/2)
            }
            for (offset,i) in candidates.enumerated() {
                for j in candidates.prefix(offset) where root(i) != root(j) {
                    let a = center(i), b = center(j)
                    let clearance = max(pour.clearance, pourRule.clearance)
                    let boundary = pour.boundary
                    guard ECADGeometry.inside(.init(x: (a.x+b.x)/2,y: (a.y+b.y)/2),boundary),
                          ECADGeometry.inside(a,document.board.outline), ECADGeometry.inside(b,document.board.outline),
                          !higher.contains(where: { other in
                              let otherNet = netByPin[other.anchor]
                              let spacing = max(clearance, other.clearance,
                                                ECADRules.rule(for: otherNet, board: document.board).clearance)
                              return ECADGeometry.inside(a,other.boundary) || ECADGeometry.inside(b,other.boundary) ||
                              other.boundary.indices.contains {
                                  ECADGeometry.segment(a,b,other.boundary[$0],other.boundary[($0+1)%other.boundary.count]) < spacing
                              }
                          }),
                          document.board.outline.indices.allSatisfy({
                              ECADGeometry.segment(a,b,document.board.outline[$0],
                                                   document.board.outline[($0+1)%document.board.outline.count]) >= pourRule.clearance
                          }),
                          boundary.indices.allSatisfy({
                              // Ignore endpoint contact with the polygon while rejecting boundary crossings.
                              ECADGeometry.segment(a,b,boundary[$0],boundary[($0+1)%boundary.count]) > 0.000001
                          }) else { continue }
                    let line = CopperGeometry(net: net,layer: pour.layer,owner: pour.id,kind: "pour",
                                              points: [a,b],radius: 0,polygon: false)
                    let nearby = index.query(ECADBox([a,b],margin: max(clearance,maxClearance)),layer: pour.layer)
                    if !nearby.contains(where: { $0.net != net &&
                        line.gap(to: $0) < max(clearance, ECADRules.rule(for: $0.net, board: document.board).clearance) - 0.000001 }) { join(i,j) }
                }
            }
        }
        var first: [Int: PinReference] = [:], result: [(PinReference,PinReference)] = []
        for (pin,i) in pinShape.sorted(by: { $0.key < $1.key }) {
            let r = root(i)
            if let other = first[r] { result.append((other,pin)) } else { first[r] = pin }
        }
        return result
    }
}
