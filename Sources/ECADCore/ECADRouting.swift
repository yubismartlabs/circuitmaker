import Foundation

public enum ECADRoutingMode: String, CaseIterable, Sendable {
    case walkaround = "Walkaround", shove = "Push and shove", hug = "Hug and push"
}
public enum ECADCorner: String, CaseIterable, Sendable {
    case diagonalFirst = "45° diagonal first", straightFirst = "45° straight first"
    case horizontal = "90° horizontal first", vertical = "90° vertical first"
}
public struct ECADRoutePlan: Sendable {
    public var points: [ECADPoint]
    public var replacements: [ECADTrace]
    public var valid: Bool
    public var message: String
    public init(points: [ECADPoint], replacements: [ECADTrace], valid: Bool, message: String) {
        self.points = points; self.replacements = replacements; self.valid = valid; self.message = message
    }
}
public enum ECADBoardIssueSeverity: String, Sendable {
    case error, warning
}
public enum ECADBoardIssueKind: String, CaseIterable, Hashable, Sendable {
    case clearance, edge, width, annularRing, holeSpacing, courtyard, keepout, unrouted, footprintReview, model, other
    public var severity: ECADBoardIssueSeverity {
        switch self {
        case .footprintReview, .model, .other: return .warning
        default: return .error
        }
    }
}
public struct ECADBoardIssue: Identifiable, Equatable, Sendable {
    public var id: String
    public var message: String
    public var position: ECADPoint?
    public var layer: PCBLayer?
    public var kind: ECADBoardIssueKind
    public var severity: ECADBoardIssueSeverity { kind.severity }
    public init(id: String, message: String, position: ECADPoint?, layer: PCBLayer?,
                kind: ECADBoardIssueKind = .other) {
        self.id = id; self.message = message; self.position = position; self.layer = layer; self.kind = kind
    }
}

public enum ECADRouter {
    public static func viaIsClear(_ via: ECADVia, snapshot: ECADSnapshot, document: ECADDocument? = nil) -> Bool {
        let d = document ?? snapshot.document
        guard let net = net(for: via.anchor,in: snapshot), via.diameter > via.drill, via.drill > 0,
              via.position.x.isFinite, via.position.y.isFinite else { return false }
        let rule = ECADRules.rule(for: net,board: d.board)
        let radius = via.diameter/2, margin = radius+rule.clearance
        guard ECADGeometry.inside(via.position,d.board.outline),
              d.board.outline.indices.allSatisfy({
                  ECADGeometry.pointSegment(via.position,d.board.outline[$0],d.board.outline[($0+1)%d.board.outline.count]) >= margin
              }) else { return false }
        for drill in ECADDrills.all(in: d) where !(drill.kind == .via && drill.owner == via.id) {
            let gap = ECADGeometry.distance(via.position, drill.center) - via.drill/2 - drill.diameter/2
            if gap < d.board.holeClearance - 0.000001 { return false }
        }
        let index = CopperIndex(CopperIndex.shapes(document: d,snapshot: snapshot))
        let reach = radius+ECADRules.maximumClearance(d.board)
        for layer in d.board.copperLayers {
            let shape = CopperGeometry(net: net,layer: layer,owner: via.id,kind: "via",points: [via.position],radius: radius,polygon: false)
            if index.query(ECADBox([via.position],margin: reach),layer: layer)
                .contains(where: { $0.net != net &&
                    shape.gap(to: $0) < ECADRules.clearance(between: net, and: $0.net, board: d.board) - 0.000001 }) { return false }
        }
        return true
    }
    public static func net(for pin: PinReference, in snapshot: ECADSnapshot) -> String? {
        snapshot.nets.values.first { $0.pins.contains(pin) }?.name
    }
    public static func corner(from a: ECADPoint, to b: ECADPoint, style: ECADCorner) -> [ECADPoint] {
        let dx = b.x-a.x, dy = b.y-a.y
        if abs(dx) < 0.000001 || abs(dy) < 0.000001 { return [a,b] }
        switch style {
        case .horizontal: return [a,.init(x: b.x,y: a.y),b]
        case .vertical: return [a,.init(x: a.x,y: b.y),b]
        case .diagonalFirst, .straightFirst:
            let m = min(abs(dx),abs(dy)), sx = dx < 0 ? -1.0 : 1.0, sy = dy < 0 ? -1.0 : 1.0
            let bend = style == .diagonalFirst ? ECADPoint(x: a.x+sx*m,y: a.y+sy*m) :
                ECADPoint(x: b.x-sx*m,y: b.y-sy*m)
            return simplify([a,bend,b])
        }
    }
    public static func simplify(_ points: [ECADPoint]) -> [ECADPoint] {
        var result: [ECADPoint] = []
        for p in points {
            if let last = result.last, ECADGeometry.distance(last,p) < 0.000001 { continue }
            result.append(p)
            while result.count >= 3 {
                let a = result[result.count-3], b = result[result.count-2], c = result[result.count-1]
                if abs((b.x-a.x)*(c.y-b.y)-(b.y-a.y)*(c.x-b.x)) < 0.000001 &&
                    (b.x-a.x)*(c.x-b.x)+(b.y-a.y)*(c.y-b.y) >= 0 {
                    result.remove(at: result.count-2)
                } else { break }
            }
        }
        return result
    }
    private static func within(_ points: [ECADPoint], outline: [ECADPoint], margin: Double) -> Bool {
        guard points.allSatisfy({ ECADGeometry.inside($0,outline) }) else { return false }
        for (a,b) in zip(points,points.dropFirst()) {
            for i in outline.indices {
                if ECADGeometry.segment(a,b,outline[i],outline[(i+1)%outline.count]) < margin - 0.000001 { return false }
            }
        }
        return true
    }
    private static func shape(_ points: [ECADPoint], net: String, layer: PCBLayer, width: Double,
                              owner: UUID = UUID()) -> CopperGeometry {
        .init(net: net,layer: layer,owner: owner,kind: "trace",points: points,radius: width/2,polygon: false)
    }
    private static func collisions(_ points: [ECADPoint], net: String, layer: PCBLayer, width: Double,
                                   board: ECADBoard, index: CopperIndex, excluding: UUID? = nil) -> [CopperGeometry] {
        let s = shape(points,net: net,layer: layer,width: width)
        let reach = ECADRules.maximumClearance(board)
        return index.query(ECADBox(points,margin: width/2+reach+0.001),layer: layer).filter {
            guard $0.net != net, $0.owner != excluding else { return false }
            return s.gap(to: $0) < ECADRules.clearance(between: net, and: $0.net, board: board) - 0.000001
        }
    }
    public static func plan(from start: ECADPoint, to end: ECADPoint, anchor: PinReference,
                            layer: PCBLayer, width: Double, mode: ECADRoutingMode, corner style: ECADCorner,
                            snapshot: ECADSnapshot, document: ECADDocument? = nil) -> ECADRoutePlan {
        let d = document ?? snapshot.document, board = d.board, direct = corner(from: start,to: end,style: style)
        guard let net = net(for: anchor,in: snapshot), board.copperLayers.contains(layer),
              width.isFinite, width > 0, direct.count >= 2,
              [start.x,start.y,end.x,end.y].allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else {
            return .init(points: direct,replacements: [],valid: false,message: "Invalid route request.")
        }
        let routeRule = ECADRules.rule(for: net,board: board), clearance = routeRule.clearance
        let maxClearance = ECADRules.maximumClearance(board)
        let shapes = CopperIndex.shapes(document: d,snapshot: snapshot), index = CopperIndex(shapes)
        func clear(_ p: [ECADPoint], _ idx: CopperIndex) -> Bool {
            p.count >= 2 && within(p,outline: board.outline,margin: width/2+clearance) &&
                collisions(p,net: net,layer: layer,width: width,board: board,index: idx).isEmpty
        }
        if clear(direct,index) { return .init(points: direct,replacements: [],valid: true,message: "Clear") }
        let blocked = collisions(direct,net: net,layer: layer,width: width,board: board,index: index)
        var shovePlan: ECADRoutePlan?
        if mode != .walkaround && !blocked.isEmpty && blocked.allSatisfy({ $0.kind == "trace" }) {
            var candidate = d, replacements: [ECADTrace] = [], success = true
            for obstacle in blocked.sorted(by: { $0.owner.uuidString < $1.owner.uuidString }) {
                guard let i = candidate.traces.firstIndex(where: { $0.id == obstacle.owner }) else { success = false; break }
                let old = candidate.traces[i]
                guard let a = old.points.first, let b = old.points.last else { success = false; break }
                let horizontal = abs(b.x-a.x) >= abs(b.y-a.y)
                var moved: ECADTrace?
                let spacing = ECADRules.clearance(between: net, and: obstacle.net, board: board)
                let obstacleEdge = ECADRules.rule(for: obstacle.net, board: board).clearance
                let increment = width/2+old.width/2+spacing+0.05
                for multiplier in [1.0,-1.0,2.0,-2.0,3.0,-3.0] {
                    let shift = multiplier*increment, dx = horizontal ? 0 : shift, dy = horizontal ? shift : 0
                    let shifted = old.points.map { ECADPoint(x: $0.x+dx,y: $0.y+dy) }
                    guard let first = shifted.first, let last = shifted.last else { continue }
                    let points = simplify(corner(from: a,to: first,style: .diagonalFirst) + shifted.dropFirst() +
                                          corner(from: last,to: b,style: .straightFirst).dropFirst())
                    let idx = CopperIndex(CopperIndex.shapes(document: candidate,snapshot: snapshot).filter { $0.owner != old.id })
                    let shiftedShape = shape(direct,net: net,layer: layer,width: width)
                    var test = old; test.points = points
                    let ownShape = shape(points,net: "shifted",layer: old.layer,width: old.width)
                    let originalShape = shape(old.points,net: obstacle.net,layer: old.layer,width: old.width)
                    let preservesJunctions = idx.query(originalShape.box,layer: old.layer).allSatisfy { other in
                        other.net != obstacle.net || originalShape.gap(to: other) > 0.001 || ownShape.gap(to: other) <= 0.001
                    }
                    if within(points,outline: board.outline,margin: old.width/2+obstacleEdge) &&
                        preservesJunctions &&
                        collisions(points,net: obstacle.net,layer: old.layer,width: old.width,board: board,index: idx).isEmpty &&
                        ownShape.gap(to: shiftedShape) >= spacing {
                        moved = test; break
                    }
                }
                guard let moved else { success = false; break }
                candidate.traces[i] = moved; replacements.append(moved)
            }
            if success && clear(direct,CopperIndex(CopperIndex.shapes(document: candidate,snapshot: snapshot))) {
                shovePlan = .init(points: direct,replacements: replacements,valid: true,message: "Moved adjacent traces")
                if mode == .shove { return shovePlan! }
            }
        }
        // Visibility graph around expanded obstacle bounds. Each edge uses the requested corner style.
        let region = ECADBox([start,end],margin: 15+maxClearance)
        let obstacles = index.query(region,layer: layer).filter { $0.net != net }
        guard obstacles.count <= 48 else {
            if let shovePlan { return shovePlan }
            return .init(points: direct,replacements: [],valid: false,message: "Too many nearby obstacles for local routing.")
        }
        var nodes = [start,end]
        for obstacle in obstacles {
            let required = ECADRules.clearance(between: net, and: obstacle.net, board: board)
            let box = ECADBox(obstacle.points,margin: obstacle.radius+required+width/2+(mode == .hug ? 0.01 : 0.04))
            nodes += [.init(x: box.minX,y: box.minY),.init(x: box.maxX,y: box.minY),
                      .init(x: box.maxX,y: box.maxY),.init(x: box.minX,y: box.maxY)]
        }
        let count = nodes.count
        var distance = Array(repeating: Double.infinity,count: count), previous = Array<Int?>(repeating: nil,count: count)
        var edgePaths: [Int: [ECADPoint]] = [:]
        var visited = Set<Int>()
        distance[0] = 0
        while let current = (0..<count).filter({ !visited.contains($0) && distance[$0].isFinite }).min(by: { distance[$0] < distance[$1] }) {
            if Task<Never,Never>.isCancelled {
                return .init(points: direct,replacements: [],valid: false,message: "Routing cancelled.")
            }
            if current == 1 { break }
            visited.insert(current)
            for next in 0..<count where !visited.contains(next) && next != current {
                // Try both miter directions to navigate tight corners.
                let styles: [ECADCorner] = [style, style == .diagonalFirst ? .straightFirst :
                    style == .straightFirst ? .diagonalFirst : style == .horizontal ? .vertical : .horizontal]
                for option in styles {
                    let path = corner(from: nodes[current],to: nodes[next],style: option)
                    guard clear(path,index) else { continue }
                    let length = zip(path,path.dropFirst()).reduce(0) { $0+ECADGeometry.distance($1.0,$1.1) }
                    if distance[current]+length < distance[next] {
                        distance[next] = distance[current]+length; previous[next] = current
                        // Reconstruct the chosen edge from its style.
                        edgePaths[current * count + next] = path
                    }
                }
            }
        }
        guard distance[1].isFinite else {
            return shovePlan ?? .init(points: direct,replacements: [],valid: false,message: "No clearance-safe route found.")
        }
        var cursor = 1, edges: [[ECADPoint]] = []
        while let prev = previous[cursor] {
            edges.append(edgePaths[prev * count + cursor] ?? [nodes[prev],nodes[cursor]]); cursor = prev
        }
        let path = simplify(edges.reversed().flatMap { $0 })
        if let shovePlan, mode == .hug {
            let directLength = zip(direct,direct.dropFirst()).reduce(0) { $0+ECADGeometry.distance($1.0,$1.1) }
            if distance[1] > directLength * 1.2 { return shovePlan }
        }
        return .init(points: gloss(path,net: net,layer: layer,width: width,board: board,index: index,
                                   outline: board.outline,style: style),
                     replacements: [],valid: true,message: "Walkaround")
    }
    static func gloss(_ points: [ECADPoint], net: String, layer: PCBLayer, width: Double,
                             board: ECADBoard, index: CopperIndex, outline: [ECADPoint], style: ECADCorner) -> [ECADPoint] {
        let clearance = ECADRules.rule(for: net, board: board).clearance
        var p = simplify(points), i = 0
        while i+2 < p.count {
            var replaced = false
            for j in stride(from: p.count-1,through: i+2,by: -1) {
                let shortcut = corner(from: p[i],to: p[j],style: style)
                let old = zip(p[i...j],p[(i+1)...j]).reduce(0) { $0+ECADGeometry.distance($1.0,$1.1) }
                let length = zip(shortcut,shortcut.dropFirst()).reduce(0) { $0+ECADGeometry.distance($1.0,$1.1) }
                if length < old-0.0001 && within(shortcut,outline: outline,margin: width/2+clearance) &&
                    collisions(shortcut,net: net,layer: layer,width: width,board: board,index: index).isEmpty {
                    p.replaceSubrange(i...j,with: shortcut); replaced = true; break
                }
            }
            if !replaced { i += 1 }
        }
        return simplify(p)
    }
}
