import Foundation
import ECADCore

enum ECADCatalog {
    static let grid = 2.54
    static func footprint(_ old: PCBFootprint) -> ECADCore.PCBFootprint {
        let pads = old.pads.map { p -> ECADPad in
            let shape: PadShape = p.shape == "circle" ? .circle : p.shape == "oval" ? .obround : p.shape == "roundrect" ? .roundrect : .rect
            return .init(padNumber: p.number,position: .init(x: p.position.x,y: p.position.y),
                         size: .init(width: p.width,height: p.height),shape: shape,drillDiameter: p.drill,rotation: p.angle)
        }
        func graphic(_ g: FootprintGraphic) -> ECADGraphic? {
            let p = g.points.map { ECADPoint(x: $0.x,y: $0.y) }
            switch g.type {
            case "line" where p.count >= 2: return .line(p[0],p[1])
            case "rect" where p.count >= 2: return .rectangle(p[0],p[1])
            case "polygon" where p.count >= 2, "poly" where p.count >= 2: return .polyline(p)
            case "arc" where p.count >= 3: return .arc(p[0],p[1],p[2])
            case "circle" where p.count >= 2:
                let r = ECADGeometry.distance(p[0],p[1])
                return .ellipse(.init(x: p[0].x-r,y: p[0].y-r),.init(x: p[0].x+r,y: p[0].y+r))
            case "text", "reference", "value":
                return p.first.map { .text(g.text ?? "",$0) }
            default: return nil
            }
        }
        let artwork = old.graphics ?? []
        let bounds = artwork.filter { $0.layer == "F.CrtYd" }.flatMap(\.points)
        let courtyard: ECADBounds? = bounds.isEmpty ? nil : .init(x: bounds.map(\.x).min()!,y: bounds.map(\.y).min()!,
            width: bounds.map(\.x).max()!-bounds.map(\.x).min()!,height: bounds.map(\.y).max()!-bounds.map(\.y).min()!)
        return .init(pads: pads,courtyard: courtyard,silkscreen: artwork.filter { $0.layer == "F.SilkS" }.compactMap(graphic),
                     needsReview: old.needsReview,holes: (old.holes ?? []).map {
                         .init(position: .init(x: $0.position.x,y: $0.position.y),diameter: $0.diameter,drillOnBoard: $0.drillOnBoard)
                     },fabrication: artwork.filter { $0.layer == "F.Fab" }.compactMap(graphic))
    }
    static func component(_ part: Part, designator: String, sheet: UUID = ECADSheet.rootID) throws -> ECADComponent {
        let id = UUID(uuidString: part.id) ?? UUID()
        let position = ECADPoint(x: part.x / 8, y: part.y / 8)
        if let definition = part.definition {
            var c = try ECADComponentAdapter.component(from: definition, designator: designator, sheetID: sheet, position: position)
            c.id = id; c.schematicRotation = part.rotation
            return c
        }
        let numbers = part.pins
        guard !numbers.isEmpty else { throw ECADValidationError("This part has no schematic pins.") }
        let half = (numbers.count + 1) / 2
        let two = numbers.count == 2
        let bodyHalfWidth = two ? 2.54 : 7.62
        let height = max(5.08, Double(half + 1) * grid)
        let pins = numbers.enumerated().map { i, n -> SymbolPin in
            let left = i < half, row = left ? i : i-half
            let y = two ? 0 : Double(row) * grid - Double(half-1) * grid / 2
            let type: ElectricalType
            if part.kind == .uno {
                type = ["5V","3V3","GND","VIN","AREF"].contains(n) ? .power : .bidirectional
            } else if part.kind == .relay && n == "IN" || part.kind == .pot && n == "SIG" {
                type = .input
            } else { type = .passive }
            return SymbolPin(pinNumber: n, pinName: n, electricalType: type,
                             position: .init(x: left ? -bodyHalfWidth-2.54 : bodyHalfWidth+2.54, y: y),
                             angle: left ? 0 : 180, length: 2.54)
        }
        let graphics: [ECADGraphic]
        switch part.kind {
        case .resistor:
            graphics = [.rectangle(.init(x: -2.54,y: -1.27), .init(x: 2.54,y: 1.27))]
        case .led:
            graphics = [.polyline([.init(x: -2.54,y: -1.8), .init(x: -2.54,y: 1.8), .init(x: 2.54,y: 0), .init(x: -2.54,y: -1.8)]),
                        .line(.init(x: 2.54,y: -1.8), .init(x: 2.54,y: 1.8))]
        case .button:
            graphics = [.line(.init(x: -2.54,y: 0), .init(x: 2.54,y: -1.27))]
        default:
            graphics = [.rectangle(.init(x: -bodyHalfWidth,y: -height/2), .init(x: bodyHalfWidth,y: height/2))]
        }
        let old = PCBLayout.footprint(part)
        return ECADComponent(id: id, designator: designator, value: part.title,
                             symbol: .init(pins: pins, graphics: graphics),
                             footprint: footprint(old), sheetID: sheet,
                             schematicPosition: position, schematicRotation: part.rotation)
    }

    static func importCircuit(_ circuit: Circuit) throws -> ECADDocument {
        var doc = ECADDocument()
        var terminals: [String: PinReference] = [:]
        for part in circuit.parts where ![.breadboard, .power, .ground].contains(part.kind) {
            let c = try component(part, designator: circuit.designators[part.id] ?? "U1")
            doc.components.append(c)
            for pin in c.symbol.pins { terminals[part.endpoint(pin.pinNumber)] = PinReference(c.id, pin.pinNumber) }
        }
        let nets = SchematicNets(circuit)
        for (name, members) in nets.members.sorted(by: { $0.key < $1.key }) {
            let pins = members.compactMap { terminals[$0] }.sorted()
            guard let first = pins.first else { continue }
            for pin in pins.dropFirst() { doc.wires.append(.init(from: .pin(first), to: .pin(pin))) }
            if let signals = nets.globalSignals[name] {
                let anchor = doc.components.first(where: { $0.id == first.componentID })
                let pin = anchor?.symbol.pins.first(where: { $0.pinNumber == first.pinNumber })
                let origin = pin.flatMap { anchor?.schematicWorld($0.position) } ?? .init(x: 0,y: 0)
                let direction = origin.x < (anchor?.schematicPosition.x ?? 0) ? -1.0 : 1.0
                for (index,signal) in signals.sorted().enumerated() {
                    let port = ECADPort(sheetID: ECADSheet.rootID, name: signal, scope: .globalPower,
                                        position: .init(x: origin.x+direction*5.08*Double(index+1),y: origin.y))
                    doc.ports.append(port)
                    doc.wires.append(.init(from: .pin(first), to: .port(port.id)))
                }
            }
        }
        if let board = circuit.pcb {
            if board.width > 0 && board.height > 0 {
                doc.board.outline = [.init(x: 0,y: 0),.init(x: board.width,y: 0),
                                     .init(x: board.width,y: board.height),.init(x: 0,y: board.height)]
                doc.board.clearance = board.clearance; doc.board.traceWidth = board.traceWidth
            }
            for f in board.footprints {
                guard let id = UUID(uuidString: f.id), let i = doc.components.firstIndex(where: { $0.id == id }) else { continue }
                doc.components[i].footprint = footprint(f)
                if f.placed { doc.placements[id] = .init(position: .init(x: f.x,y: f.y),rotation: f.rotation) }
            }
            func pin(_ terminal: String) -> PinReference? {
                let fields = terminal.split(separator: ":",maxSplits: 1).map(String.init)
                guard fields.count == 2, let id = UUID(uuidString: fields[0]),
                      doc.components.contains(where: { $0.id == id && $0.symbol.pins.contains(where: { $0.pinNumber == fields[1] }) }) else { return nil }
                return .init(id,fields[1])
            }
            for t in board.traces {
                guard let anchor = pin(t.terminal), t.points.count >= 2 else { continue }
                doc.traces.append(.init(id: UUID(uuidString: t.id) ?? UUID(),anchor: anchor,
                    layer: t.layer == .top ? .topCopper : .bottomCopper,width: t.width,
                    points: t.points.map { .init(x: $0.x,y: $0.y) }))
            }
            for v in board.vias {
                guard let anchor = pin(v.terminal) else { continue }
                doc.vias.append(.init(id: UUID(uuidString: v.id) ?? UUID(),anchor: anchor,
                                      position: .init(x: v.point.x,y: v.point.y),diameter: v.diameter,drill: v.drill))
            }
        }
        return doc
    }

    static func nextDesignator(_ kind: PartKind, in doc: ECADDocument) -> String {
        let prefix: String
        switch kind {
        case .resistor: prefix = "R"
        case .led, .rgb: prefix = "D"
        case .button: prefix = "SW"
        case .pot: prefix = "RV"
        case .buzzer: prefix = "BZ"
        case .relay: prefix = "K"
        default: prefix = "U"
        }
        let used = Set(doc.components.map { $0.designator.uppercased() })
        var n = 1
        while used.contains(prefix + String(n)) { n += 1 }
        return prefix + String(n)
    }
}
