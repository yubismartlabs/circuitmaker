import Foundation
import ECADCore

public struct ECADBOMRow: Codable, Equatable, Sendable {
    public var designators: [String]
    public var quantity: Int
    public var value: String
    public var mpn: String?
    public var manufacturer: String?
    public var distributor: String?
    public var sku: String?
    public var unitPrice: Decimal?
    public var extendedPrice: Decimal?
    public var currency: String?
    public var stock: Int?
    public var lifecycle: LifecycleStatus
    public var updatedAt: Date?
}

public enum ECADManufacturing {
    public static func bom(_ document: ECADDocument) -> [ECADBOMRow] {
        struct Key: Hashable { var value: String; var mpn: String?; var supply: String; var footprint: String }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let groups = Dictionary(grouping: document.components) { c in
            let data = (try? encoder.encode(c.supplyInfo)) ?? Data()
            let footprint = (try? encoder.encode(c.footprint)) ?? Data()
            return Key(value: c.value,mpn: c.mpn,supply: data.base64EncodedString(),footprint: footprint.base64EncodedString())
        }
        return groups.values.compactMap { components -> ECADBOMRow? in
            guard let c = components.first else { return nil }
            // Preserve the user's supplier ordering. No network refresh is implied.
            let s = c.supplyInfo.first, count = components.count
            return .init(designators: components.map(\.designator).sorted(),quantity: count,value: c.value,
                         mpn: c.mpn ?? s?.mpn,manufacturer: s?.manufacturer,distributor: s?.distributor,
                         sku: s?.distributorSKU,unitPrice: s?.unitPrice,
                         extendedPrice: s?.unitPrice.map { $0 * Decimal(count) },currency: s?.currency,
                         stock: s?.stockCount,lifecycle: s?.lifecycleStatus ?? .unknown,updatedAt: s?.updatedAt)
        }.sorted { ($0.designators.first ?? "") < ($1.designators.first ?? "") }
    }
    public static func csv(_ rows: [ECADBOMRow]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [["Designators","Quantity","Value","MPN","Manufacturer","Distributor","SKU","Unit price","Extended price","Currency","Stock","Lifecycle","Snapshot date"]]
        for r in rows {
            lines.append([r.designators.joined(separator: " "),String(r.quantity),r.value,r.mpn ?? "",r.manufacturer ?? "",
                          r.distributor ?? "",r.sku ?? "",r.unitPrice.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",
                          r.extendedPrice.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",r.currency ?? "",
                          r.stock.map(String.init) ?? "",r.lifecycle.rawValue,r.updatedAt.map { iso.string(from: $0) } ?? ""])
        }
        return csvLines(lines)
    }
    public static func csvLines(_ lines: [[String]]) -> String {
        lines.map { $0.map { "\"" + $0.replacingOccurrences(of: "\"",with: "\"\"") + "\"" }.joined(separator: ",") }
            .joined(separator: "\n") + "\n"
    }
    public static func bomFiles(_ d: ECADDocument) throws -> [String: Data] {
        let rows = bom(d), encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        return ["BOM.csv": Data(csv(rows).utf8),"BOM.json": try encoder.encode(rows)]
    }

    /// RS-274X and Excellon output in millimeters. The board coordinate system has Y down.
    /// Pour cells are the same conservative preview geometry shown in the editor.
    public static func fabricationFiles(_ snapshot: ECADSnapshot) throws -> [String: Data] {
        let d = snapshot.document
        guard d.board.outline.allSatisfy({ abs($0.x) < 9999 && abs($0.y) < 9999 }) else {
            throw ExportError.invalid("Board coordinates exceed the Gerber 4.6 format.")
        }
        var coordinates = d.traces.flatMap(\.points) + d.vias.map(\.position) + d.pours.flatMap(\.boundary)
        for c in d.components {
            guard let p = d.placements[c.id] else { continue }
            coordinates += c.footprint.pads.flatMap { ECADGeometry.padPolygon($0,placement: p) }
            coordinates += c.footprint.holes.map { p.world($0.position) }
            for g in c.footprint.silkscreen { coordinates += ECADGraphicGeometry.paths(g).flatMap { $0.map(p.world) } }
        }
        guard coordinates.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 9999 && abs($0.y) < 9999 }) else {
            throw ExportError.invalid("A board feature exceeds the Gerber 4.6 coordinate range.")
        }
        var files = try bomFiles(d)
        func put(_ name: String, _ lines: [String]) { files[name] = Data((lines.joined(separator: "\n")+"\n").utf8) }
        func coord(_ p: ECADPoint) -> String {
            "X\(Int((p.x*1_000_000).rounded()))Y\(Int((-p.y*1_000_000).rounded()))"
        }
        func num(_ n: Double) -> String { String(format: "%.6f",locale: Locale(identifier: "en_US_POSIX"),n) }
        struct Gerber {
            var function: String
            var apertures: [String:Int] = [:]
            var commands: [String] = []
            mutating func aperture(_ diameter: Double) -> Int {
                let key = String(format: "%.6f",locale: Locale(identifier: "en_US_POSIX"),max(0.001,diameter))
                if let n = apertures[key] { return n }
                let n = apertures.count+10; apertures[key] = n; return n
            }
            func output() -> [String] {
                let defs = apertures.sorted { $0.value < $1.value }.map { "%ADD\($0.value)C,\($0.key)*%" }
                let polarity = function.hasPrefix("Soldermask") ? "%TF.FilePolarity,Negative*%" : "%TF.FilePolarity,Positive*%"
                return ["G04 CircuitMaker*","%TF.FileFunction,\(function)*%",polarity,"%FSLAX46Y46*%","%MOMM*%","%LPD*%"] + defs + ["G01*"] + commands + ["M02*"]
            }
        }
        func stroke(_ points: [ECADPoint], width: Double, into g: inout Gerber) {
            guard let first = points.first, points.count >= 2 else { return }
            let a = g.aperture(width)
            g.commands += ["D\(a)*",coord(first)+"D02*"] + points.dropFirst().map { coord($0)+"D01*" }
        }
        func region(_ points: [ECADPoint], into g: inout Gerber) {
            guard let first = points.first, points.count >= 3 else { return }
            let a = g.aperture(0.1)
            g.commands += ["D\(a)*","G36*",coord(first)+"D02*"] +
                (Array(points.dropFirst())+[first]).map { coord($0)+"D01*" } + ["G37*"]
        }
        for (i,layer) in d.board.copperLayers.enumerated() {
            let side = layer == .topCopper ? "Top" : layer == .bottomCopper ? "Bot" : "Inr"
            var g = Gerber(function: "Copper,L\(i+1),\(side)")
            for c in d.components {
                guard let p = d.placements[c.id] else { continue }
                for pad in c.footprint.pads where (pad.drillDiameter ?? 0) > 0 || layer == (p.bottom ? .bottomCopper : .topCopper) {
                    region(ECADGeometry.padPolygon(pad,placement: p),into: &g)
                }
            }
            for t in d.traces where t.layer == layer { stroke(t.points,width: t.width,into: &g) }
            for v in d.vias { let a = g.aperture(v.diameter); g.commands += ["D\(a)*",coord(v.position)+"D03*"] }
            for pour in d.pours where pour.layer == layer {
                for s in ECADPourEngine.fill(pour,snapshot: snapshot) {
                    region([.init(x: s.x,y: s.y),.init(x: s.x+s.width,y: s.y),
                            .init(x: s.x+s.width,y: s.y+s.height),.init(x: s.x,y: s.y+s.height)],into: &g)
                }
            }
            put("Copper-L\(i+1).gbr",g.output())
        }
        for bottom in [false,true] {
            let side = bottom ? "Bot" : "Top"
            var mask = Gerber(function: "Soldermask,\(side)")
            var silk = Gerber(function: "Legend,\(side)")
            for c in d.components {
                guard let p = d.placements[c.id] else { continue }
                for pad in c.footprint.pads where (pad.drillDiameter ?? 0) > 0 || p.bottom == bottom {
                    var opening = pad; opening.size.width += 0.1; opening.size.height += 0.1
                    region(ECADGeometry.padPolygon(opening,placement: p),into: &mask)
                }
                if p.bottom == bottom {
                    for graphic in c.footprint.silkscreen {
                        for path in ECADGraphicGeometry.paths(graphic) { stroke(path.map(p.world),width: 0.12,into: &silk) }
                    }
                    for (a,b) in referenceStrokes(c.designator) {
                        stroke([p.world(a),p.world(b)],width: 0.12,into: &silk)
                    }
                }
            }
            put("Mask-\(side).gbr",mask.output()); put("Legend-\(side).gbr",silk.output())
        }
        var outline = Gerber(function: "Profile,NP")
        stroke(d.board.outline + [d.board.outline[0]],width: 0.1,into: &outline)
        put("Outline.gbr",outline.output())
        var plated = d.vias.map { ($0.position,$0.drill) }, nonplated: [(ECADPoint,Double)] = []
        for c in d.components {
            guard let p = d.placements[c.id] else { continue }
            for pad in c.footprint.pads { if let drill = pad.drillDiameter { plated.append((p.world(pad.position),drill)) } }
            for h in c.footprint.holes where h.drillOnBoard { nonplated.append((p.world(h.position),h.diameter)) }
        }
        func drill(_ holes: [(ECADPoint,Double)]) -> [String] {
            let sizes = Set(holes.map { num($0.1) }).sorted()
            var out = ["M48","METRIC,TZ"]
            for (i,s) in sizes.enumerated() { out.append("T\(i+1)C\(s)") }
            out += ["%","G90"]
            for (i,s) in sizes.enumerated() {
                out.append("T\(i+1)")
                for (p,d) in holes where num(d) == s { out.append("X\(num(p.x))Y\(num(-p.y))") }
            }
            return out + ["M30"]
        }
        put("Plated.drl",drill(plated)); put("Nonplated.drl",drill(nonplated))
        var placements = [["Designator","Value","X mm","Y mm","Rotation degrees","Side"]]
        for c in d.components.sorted(by: { $0.designator < $1.designator }) {
            if let p = d.placements[c.id] {
                placements.append([c.designator,c.value,num(p.position.x),num(-p.position.y),num(-p.rotation),p.bottom ? "Bottom" : "Top"])
            }
        }
        files["Placement.csv"] = Data(csvLines(placements).utf8)
        files["README.txt"] = Data("""
        CircuitMaker ECAD manufacturing output
        Units: millimeters. Origin: document origin. Gerber and drill Y coordinates are inverted from the editor.
        Masks use 0.05 mm expansion. Vias are tented. Pad drills are plated; mechanical holes are nonplated.
        Copper pours use the editor's conservative raster preview and approximate thermal relief.
        No paste, assembly drawings, impedance data or fabrication stackup are included.
        Verify all layers, drill coordinates, clearances, mask openings and board outline in an independent Gerber viewer before ordering.
        BOM prices and stock are stored supplier snapshots and may be outdated.
        """.utf8)
        return files
    }
    public enum ExportError: LocalizedError {
        case invalid(String)
        public var errorDescription: String? { if case let .invalid(s) = self { return s }; return nil }
    }
    private static func referenceStrokes(_ name: String) -> [(ECADPoint,ECADPoint)] {
        let segments: [(Double,Double,Double,Double)] = [(0,0,1,0),(1,0,1,1),(1,1,1,2),(0,2,1,2),(0,1,0,2),(0,0,0,1),(0,1,1,1)]
        let glyphs: [Character:String] = ["0":"abcdef","1":"bc","2":"abged","3":"abgcd","4":"fgbc","5":"afgcd","6":"afgecd","7":"abc","8":"abcdefg","9":"abfgcd","R":"abfge","U":"febcd","D":"abcdef","C":"afed","J":"bcde","K":"feg","L":"fed","Q":"abcdef","S":"afgcd","B":"fegcd","T":"ad","V":"febcd","Y":"bgcd","X":"bge","P":"abfge","F":"afge","G":"afedcg","H":"fegbc","I":"adj","M":"febc","N":"febc","W":"febci","Z":"abged"]
        var result: [(ECADPoint,ECADPoint)] = []
        let chars = Array(name.uppercased()), start = -Double(chars.count)*0.55/2
        for (i,c) in chars.enumerated() {
            for s in glyphs[c] ?? "" {
                guard let n = Array("abcdefg").firstIndex(of: s) else { continue }
                let (x,y,u,v) = segments[n], left = start+Double(i)*0.55
                result.append((.init(x: left+x*0.4,y: -2+y*0.4),.init(x: left+u*0.4,y: -2+v*0.4)))
            }
        }
        return result
    }
}
