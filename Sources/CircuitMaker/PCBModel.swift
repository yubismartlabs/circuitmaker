import Foundation

enum CopperLayer: String, Codable, CaseIterable, Identifiable {
    case top = "Top", bottom = "Bottom"
    var id: String { rawValue }
}
struct PCBPoint: Codable, Equatable {
    var x: Double
    var y: Double
    var cg: CGPoint { CGPoint(x: x, y: y) }
    init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    init(_ p: CGPoint) { x = p.x; y = p.y }
    func rotated(_ degrees: Double) -> PCBPoint {
        let a = degrees * .pi / 180
        return PCBPoint(x*cos(a) - y*sin(a), x*sin(a) + y*cos(a))
    }
}
struct PCBPad: Codable, Equatable, Identifiable {
    var number: String
    var position: PCBPoint
    var width: Double
    var height: Double
    var drill: Double?
    var angle: Double = 0
    var shape: String = "rect"
    var label: String? = nil
    var unconnected: Bool? = nil
    var id: String { number }
}
struct PCBMechanicalHole: Codable, Equatable {
    var position: PCBPoint
    var diameter: Double
    var drillOnBoard: Bool = true
}
struct PCBFootprint: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var x: Double = 20
    var y: Double = 20
    var rotation: Double = 0
    var placed = false
    var pads: [PCBPad]
    var needsReview = false
    var reference: String? = nil
    var graphics: [FootprintGraphic]? = nil
    var holes: [PCBMechanicalHole]? = nil
    var isModule: Bool? = nil
    var internalConnections: Bool? = nil
    func world(_ p: PCBPoint) -> PCBPoint {
        let r = p.rotated(rotation)
        return PCBPoint(x + r.x, y + r.y)
    }
}
struct PCBTrace: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var terminal: String
    var layer: CopperLayer
    var width: Double
    var points: [PCBPoint]
}
struct PCBVia: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    var terminal: String
    var point: PCBPoint
    var diameter: Double = 0.8
    var drill: Double = 0.4
}
struct PCBLayout: Codable, Equatable {
    var width: Double = 80
    var height: Double = 60
    var clearance: Double = 0.25
    var traceWidth: Double = 0.4
    var footprints: [PCBFootprint] = []
    var traces: [PCBTrace] = []
    var vias: [PCBVia] = []

    mutating func synchronize(_ circuit: Circuit) {
        let parts = circuit.parts.filter { ![.breadboard, .power, .ground].contains($0.kind) }
        let ids = Set(parts.map(\.id))
        footprints.removeAll { !ids.contains($0.id) }
        for part in parts where !footprints.contains(where: { $0.id == part.id }) {
            var footprint = Self.footprint(part)
            footprint.reference = circuit.designators[part.id]
            footprints.append(footprint)
        }
        for part in parts where part.kind == .uno && traces.isEmpty && vias.isEmpty {
            if let i = footprints.firstIndex(where: {
                $0.id == part.id && $0.name == "Arduino Uno · generic" && $0.needsReview &&
                $0.pads.map(\.number) == Array(part.pins.prefix(23)) &&
                $0.pads.allSatisfy { $0.width == 1.8 && $0.height == 1.8 && $0.drill == 0.9 }
            }), var module = UnoModule.footprint() {
                let old = footprints[i]
                module.id = old.id; module.x = old.x; module.y = old.y
                module.rotation = old.rotation; module.placed = old.placed; module.reference = old.reference
                footprints[i] = module
            }
        }
        for i in footprints.indices { footprints[i].reference = circuit.designators[footprints[i].id] }
        let valid = Set(footprints.flatMap { f in f.pads.map { f.id + ":" + $0.number } })
        traces.removeAll { !valid.contains($0.terminal) }
        vias.removeAll { !valid.contains($0.terminal) }
    }
    static func footprint(_ part: Part) -> PCBFootprint {
        let pins = part.pins
        if part.kind == .uno, var module = UnoModule.footprint() {
            module.id = part.id
            return module
        }
        if part.kind == .custom, let pads = part.definition?.pads, !pads.isEmpty {
            let cx = (pads.map { $0.position.x }.min()! + pads.map { $0.position.x }.max()!) / 2
            let cy = (pads.map { $0.position.y }.min()! + pads.map { $0.position.y }.max()!) / 2
            let graphics = part.definition?.footprintGraphics?.map { graphic in
                var g = graphic
                g.points = graphic.points.map { GraphicPoint(x: $0.x-cx, y: $0.y-cy) }
                return g
            }
            let holes = part.definition?.holes?.map {
                PCBMechanicalHole(position: PCBPoint($0.position.x-cx,$0.position.y-cy), diameter: $0.diameter)
            }
            return PCBFootprint(id: part.id, name: part.title, pads: pads.filter { !$0.number.isEmpty }.map {
                PCBPad(number: $0.number, position: PCBPoint($0.position.x-cx, $0.position.y-cy),
                       width: $0.width, height: $0.height, drill: $0.drill,
                       angle: -$0.angle, shape: $0.shape)
            }, needsReview: (graphics?.isEmpty ?? true) || pads.contains { !["rect","circle","oval","roundrect"].contains($0.shape) ||
                ($0.type == "thru_hole" && ($0.drill ?? 0) <= 0) }, graphics: graphics, holes: holes)
        }
        let pitch = part.kind == .resistor ? 7.62 : 2.54
        let pads: [PCBPad]
        if pins.count == 2 {
            pads = pins.enumerated().map { i, pin in
                PCBPad(number: pin, position: PCBPoint((Double(i)-0.5)*pitch, 0),
                       width: 1.8, height: 1.8, drill: 0.9, shape: i == 0 ? "rect" : "circle")
            }
        } else {
            let half = max(1, (pins.count + 1)/2)
            pads = pins.enumerated().map { i, pin in
                let left = i < half, row = left ? i : i-half
                return PCBPad(number: pin, position: PCBPoint(left ? -3.81 : 3.81,
                    (Double(row)-Double(half-1)/2)*2.54), width: 1.8, height: 1.8,
                    drill: 0.9, shape: i == 0 ? "rect" : "circle")
            }
        }
        // Generic packages are editable placeholders, including the Uno header adapter.
        return PCBFootprint(id: part.id, name: part.title + " · generic", pads: pads, needsReview: true,
                            graphics: PCBArtwork.generic(kind: part.kind, pads: pads))
    }
}

// Wires and breadboard sockets share the same connectivity used by the simulator.
struct SchematicNets {
    var byTerminal: [String: String] = [:]
    var members: [String: [String]] = [:]
    var globalSignals: [String: Set<String>] = [:]
    var conflictingGlobals: [String] = []
    var labelsByNet: [String: Set<String>] = [:]
    init(_ circuit: Circuit) {
        var parent: [String: String] = [:]
        let parts = Dictionary(circuit.parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func canonical(_ s: String) -> String {
            let fields = s.split(separator: ":").map(String.init)
            if fields.count == 2, let part = parts[fields[0]] {
                if part.kind == .ground { return "global:GND" }
                if part.kind == .power { return part.value == 3.3 ? "global:3V3" : "global:5V" }
                if part.kind == .uno && ["GND", "5V", "3V3"].contains(fields[1]) { return "global:" + fields[1] }
            }
            guard fields.count == 3, fields[1] == "hole" else { return s }
            let hole = fields[2]
            let row = String(hole.drop(while: { !$0.isNumber }))
            let group = String(hole.prefix(while: { !$0.isNumber }))
            if ["A","B","C","D","E"].contains(group) { return fields[0] + ":bank:L" + row }
            if ["F","G","H","I","J"].contains(group) { return fields[0] + ":bank:R" + row }
            return fields[0] + ":rail:" + group
        }
        func root(_ input: String) -> String {
            var key = canonical(input)
            if parent[key] == nil { parent[key] = key }
            while let next = parent[key], next != key { key = next }
            return key
        }
        for wire in circuit.wires {
            let a = root(wire.from), b = root(wire.to)
            if a != b { parent[b] = a }
        }
        for label in circuit.netLabels ?? [] {
            let a = root(label.endpoint), b = root("label:" + label.name)
            if a != b { parent[b] = a }
        }
        var groups: [String: [String]] = [:]
        for part in circuit.parts where ![.breadboard, .power, .ground].contains(part.kind) {
            for pin in part.pins {
                let key = part.endpoint(pin)
                groups[root(key), default: []].append(key)
            }
        }
        for (rootKey, group) in groups {
            let sorted = group.sorted()
            let labels = Set((circuit.netLabels ?? []).filter { root("label:" + $0.name) == rootKey }.map(\.name))
            guard let first = sorted.first else { continue }
            let name = labels.sorted().first ?? first
            if !labels.isEmpty { labelsByNet[name] = labels }
            members[name] = sorted
            for terminal in sorted { byTerminal[terminal] = name }
        }
        for signal in ["GND", "5V", "3V3"] where parent["global:" + signal] != nil {
            let r = root("global:" + signal)
            if let group = groups[r], let terminal = group.first, let name = byTerminal[terminal] {
                globalSignals[name, default: []].insert(signal)
            }
        }
        conflictingGlobals = globalSignals.filter { $0.value.count > 1 }.map(\.key).sorted()
    }
}

enum SchematicChecks {
    static func check(_ circuit: Circuit) -> [String] {
        let nets = SchematicNets(circuit), refs = circuit.designators
        var issues: [String] = []
        for net in nets.conflictingGlobals {
            issues.append("Power short on \(net): \(nets.globalSignals[net, default: []].sorted().joined(separator: ", ")).")
        }
        for (net, labels) in nets.labelsByNet where labels.count > 1 {
            issues.append("Conflicting labels on \(net): \(labels.sorted().joined(separator: ", ")).")
        }
        var outputs: [String: [String]] = [:]
        for part in circuit.parts where ![.breadboard, .power, .ground, .uno].contains(part.kind) {
            let ref = refs[part.id] ?? part.title
            for pin in part.pins {
                let terminal = part.endpoint(pin)
                guard let net = nets.byTerminal[terminal] else { continue }
                let members = nets.members[net] ?? []
                let global = nets.globalSignals[net] ?? []
                let type = part.definition?.pins.first(where: { $0.number == pin })?.electrical ?? ""
                if type == "output" || type == "power_out" { outputs[net, default: []].append(ref + "." + pin) }
                if members.count == 1 && global.isEmpty && type != "no_connect" {
                    issues.append("\(ref) pin \(pin) is unconnected.")
                }
            }
            if part.kind == .led || part.kind == .rgb {
                let hasResistor = part.pins.compactMap { nets.byTerminal[part.endpoint($0)] }.contains { net in
                    (nets.members[net] ?? []).contains { terminal in
                        let id = terminal.split(separator: ":").first.map(String.init)
                        return circuit.parts.contains { $0.id == id && $0.kind == .resistor }
                    }
                }
                if !hasResistor { issues.append("\(ref) has no directly connected current-limiting resistor.") }
            }
        }
        for pins in outputs.values where pins.count > 1 {
            issues.append("Multiple outputs share a net: " + pins.joined(separator: ", ") + ".")
        }
        return issues
    }
}
