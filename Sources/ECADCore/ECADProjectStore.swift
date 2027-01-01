import Foundation
import Observation

public struct ECADValidationError: LocalizedError {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

private struct DisjointSet<Key: Hashable> {
    private var parents: [Key: Key] = [:]
    mutating func root(_ key: Key) -> Key {
        var current = key
        while let parent = parents[current], parent != current { current = parent }
        var node = key
        while let parent = parents[node], parent != current {
            parents[node] = current; node = parent
        }
        return current
    }
    mutating func join(_ a: Key, _ b: Key) {
        let x = root(a), y = root(b)
        if x != y { parents[y] = x }
    }
}

/// Pure model validation and connectivity resolution, independent of the UI.
public enum ECADResolver {
    public static func resolve(_ document: ECADDocument) throws -> ECADSnapshot {
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw ECADValidationError(message) }
        }
        func finite(_ p: ECADPoint) -> Bool {
            p.x.isFinite && p.y.isFinite && abs(p.x) <= 100_000 && abs(p.y) <= 100_000
        }
        func graphicValid(_ g: ECADGraphic) -> Bool {
            switch g {
            case let .line(a,b), let .rectangle(a,b), let .ellipse(a,b): return finite(a) && finite(b)
            case let .arc(a,b,c): return finite(a) && finite(b) && finite(c)
            case let .polyline(points): return points.allSatisfy(finite)
            case let .text(_,p): return finite(p)
            }
        }
        try require(document.formatVersion == 1, "Unsupported ECAD document version.")
        let board = document.board
        try require(ECADGeometry.validPolygon(board.outline) &&
                    board.outline.allSatisfy { abs($0.x) <= 100_000 && abs($0.y) <= 100_000 },
                    "Board outline must be a simple, finite polygon.")
        try require(board.copperLayers == [.topCopper,.bottomCopper] ||
                    board.copperLayers == [.topCopper,.innerCopper1,.innerCopper2,.bottomCopper],
                    "Choose a two-layer or four-layer copper stack.")
        try require([board.clearance,board.traceWidth,board.viaDiameter,board.viaDrill].allSatisfy { $0.isFinite && $0 > 0 } &&
                    board.viaDiameter > board.viaDrill, "Invalid board rules or via dimensions.")
        try require(board.holeClearance.isFinite && board.holeClearance >= 0 && board.holeClearance <= 1000,
                    "Invalid hole clearance.")
        try require(board.minAnnularRing.isFinite && board.minAnnularRing >= 0 && board.minAnnularRing <= 1000,
                    "Invalid minimum annular ring.")
        try require(board.courtyardClearance.isFinite && board.courtyardClearance >= 0 && board.courtyardClearance <= 1000,
                    "Invalid courtyard clearance.")
        try require(board.netClasses.count <= 64, "Too many net classes.")
        try require(Set(board.netClasses.map(\.id)).count == board.netClasses.count, "Duplicate net class IDs.")
        var classNames = Set<String>()
        for netClass in board.netClasses {
            let name = netClass.name.trimmingCharacters(in: .whitespacesAndNewlines)
            try require(!name.isEmpty && classNames.insert(name.uppercased()).inserted,
                        "Net class names must be non-empty and unique.")
            try require(!netClass.patterns.isEmpty && netClass.patterns.count <= 64 &&
                        netClass.patterns.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 128 },
                        "Net class \(name) needs at least one non-empty pattern.")
            try require([netClass.clearance,netClass.traceWidth,netClass.viaDiameter,netClass.viaDrill].allSatisfy { $0.isFinite && $0 > 0 } &&
                        netClass.viaDiameter > netClass.viaDrill, "Invalid dimensions on net class \(name).")
            if let minimum = netClass.minTraceWidth {
                try require(minimum.isFinite && minimum > 0, "Invalid minimum trace width on net class \(name).")
            }
        }
        try require(Set(document.sheets.map(\.id)).count == document.sheets.count, "Duplicate sheet IDs.")
        let sheets = Dictionary(uniqueKeysWithValues: document.sheets.map { ($0.id, $0) })
        try require(sheets[ECADSheet.rootID]?.parentID == nil && sheets[ECADSheet.rootID] != nil, "The root sheet is missing or has a parent.")
        for sheet in document.sheets {
            try require(!sheet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "A sheet needs a name.")
            try require(finite(sheet.position), "Invalid sheet symbol position.")
            var visited = Set<UUID>(), current = sheet.id
            while current != ECADSheet.rootID {
                try require(visited.insert(current).inserted, "Sheet hierarchy contains a cycle.")
                guard let parent = sheets[current]?.parentID, sheets[parent] != nil else {
                    throw ECADValidationError("A sheet has a missing parent.")
                }
                current = parent
            }
        }
        let siblings = Dictionary(grouping: document.sheets.filter { $0.parentID != nil }, by: { $0.parentID! })
        for children in siblings.values {
            try require(Set(children.map { $0.name }).count == children.count, "Sibling sheets must have distinct names.")
        }
        func sheetPath(_ id: UUID) -> String {
            guard id != ECADSheet.rootID, let sheet = sheets[id], let parent = sheet.parentID else { return "" }
            let prefix = sheetPath(parent)
            return prefix.isEmpty ? sheet.name : prefix + "/" + sheet.name
        }
        try require(Set(document.components.map(\.id)).count == document.components.count, "Duplicate component IDs.")
        let components = Dictionary(uniqueKeysWithValues: document.components.map { ($0.id, $0) })
        var allPins = Set<PinReference>()
        var warnings: [String] = []
        var designators = Set<String>()
        for c in document.components {
            try require(c.bodyHeightMM.map { $0.isFinite && $0 > 0 && $0 <= 1000 } ?? true, "Invalid body height on \(c.designator).")
            if let model = c.model3D {
                try require([model.offset.x,model.offset.y,model.offset.z,model.rotation.x,model.rotation.y,model.rotation.z].allSatisfy(\.isFinite),
                            "Invalid 3D model transform on \(c.designator).")
            }
            try require(sheets[c.sheetID] != nil, "Component refers to an unknown sheet.")
            try require(finite(c.schematicPosition) && c.schematicRotation.isFinite, "Invalid schematic placement on \(c.designator).")
            try require(!c.designator.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "A component needs a designator.")
            if !designators.insert(c.designator.uppercased()).inserted { warnings.append("Duplicate designator \(c.designator).") }
            let numbers = c.symbol.pins.map(\.pinNumber)
            try require(Set(numbers).count == numbers.count && numbers.allSatisfy { !$0.isEmpty }, "Invalid or duplicate symbol pins on \(c.designator).")
            for pin in c.symbol.pins {
                try require(finite(pin.position) && pin.angle.isFinite && pin.length.isFinite && pin.length >= 0, "Invalid pin geometry on \(c.designator).")
                allPins.insert(PinReference(c.id, pin.pinNumber))
            }
            try require(c.symbol.graphics.allSatisfy(graphicValid) && c.footprint.silkscreen.allSatisfy(graphicValid) && c.footprint.fabrication.allSatisfy(graphicValid), "Invalid graphics on \(c.designator).")
            for pad in c.footprint.pads {
                try require(!pad.padNumber.isEmpty && finite(pad.position) && pad.size.width.isFinite && pad.size.height.isFinite &&
                            pad.size.width > 0 && pad.size.height > 0 && pad.rotation.isFinite &&
                            pad.size.width <= 1000 && pad.size.height <= 1000 &&
                            (pad.drillDiameter.map { $0.isFinite && $0 > 0 } ?? true), "Invalid pad geometry on \(c.designator).")
            }
            for hole in c.footprint.holes {
                try require(finite(hole.position) && hole.diameter.isFinite && hole.diameter > 0 && hole.diameter <= 1000,
                            "Invalid mechanical hole on \(c.designator).")
            }
            let padNumbers = Set(c.footprint.pads.map(\.padNumber))
            try require(Set(c.pinToPadNumbers.keys).isSubset(of: Set(numbers)), "Pin mapping references an unknown pin on \(c.designator).")
            for pin in numbers where !padNumbers.isEmpty {
                let mapped = c.padNumbers(for: pin)
                if mapped.isEmpty || !Set(mapped).isSubset(of: padNumbers) {
                    warnings.append("\(c.designator) pin \(pin) has no complete footprint mapping.")
                }
            }
            if let r = c.footprint.courtyard {
                try require(!r.isNull && !r.isInfinite && r.origin.x.isFinite && r.origin.y.isFinite &&
                            r.width.isFinite && r.height.isFinite && r.width >= 0 && r.height >= 0, "Invalid courtyard.")
            }
            for supply in c.supplyInfo {
                try require(supply.stockCount.map { $0 >= 0 } ?? true, "Negative stock count on \(c.designator).")
                if let price = supply.unitPrice {
                    try require(!price.isNaN && price >= 0, "Invalid unit price on \(c.designator).")
                }
            }
            if let model = c.model3D {
                let ext = URL(fileURLWithPath: model.file).pathExtension.lowercased()
                try require(["usdz", "obj", "step", "stp"].contains(ext) &&
                            [model.offset.x, model.offset.y, model.offset.z, model.rotation.x,
                             model.rotation.y, model.rotation.z].allSatisfy { $0.isFinite },
                            "Invalid 3D asset reference on \(c.designator).")
            }
        }
        try require(Set(document.junctions.map(\.id)).count == document.junctions.count &&
                    Set(document.ports.map(\.id)).count == document.ports.count &&
                    Set(document.sheetEntries.map(\.id)).count == document.sheetEntries.count &&
                    Set(document.wires.map(\.id)).count == document.wires.count &&
                    Set(document.labels.map(\.id)).count == document.labels.count &&
                    Set(document.buses.map(\.id)).count == document.buses.count &&
                    Set(document.busEntries.map(\.id)).count == document.busEntries.count &&
                    Set(document.vias.map(\.id)).count == document.vias.count &&
                    Set(document.pours.map(\.id)).count == document.pours.count &&
                    Set(document.traces.map(\.id)).count == document.traces.count &&
                    Set(document.textNotes.map(\.id)).count == document.textNotes.count &&
                    Set(document.keepouts.map(\.id)).count == document.keepouts.count &&
                    Set(document.dimensions.map(\.id)).count == document.dimensions.count, "Duplicate object IDs.")
        let junctions = Dictionary(uniqueKeysWithValues: document.junctions.map { ($0.id, $0) })
        let ports = Dictionary(uniqueKeysWithValues: document.ports.map { ($0.id, $0) })
        let entries = Dictionary(uniqueKeysWithValues: document.sheetEntries.map { ($0.id, $0) })
        for j in document.junctions {
            try require(sheets[j.sheetID] != nil && finite(j.position), "Invalid junction.")
        }
        for p in document.ports {
            try require(sheets[p.sheetID] != nil && finite(p.position) && !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Invalid port.")
        }
        for e in document.sheetEntries {
            try require(sheets[e.childSheetID]?.parentID != nil && ports[e.portID]?.sheetID == e.childSheetID && finite(e.position),
                        "Sheet entry must reference a port on its child sheet.")
        }
        func sheetOf(_ end: ECADWireEnd) -> UUID? {
            switch end {
            case let .pin(pin): return allPins.contains(pin) ? components[pin.componentID]?.sheetID : nil
            case let .junction(id): return junctions[id]?.sheetID
            case let .port(id): return ports[id]?.sheetID
            case let .sheetEntry(id): return entries[id].flatMap { sheets[$0.childSheetID]?.parentID }
            }
        }
        var graph = DisjointSet<ECADWireEnd>()
        for wire in document.wires {
            guard let a = sheetOf(wire.from), let b = sheetOf(wire.to), a == b else {
                throw ECADValidationError("A wire must join valid endpoints on the same sheet.")
            }
            try require(wire.points.allSatisfy(finite), "Invalid wire geometry.")
            graph.join(wire.from, wire.to)
        }
        for e in document.sheetEntries { graph.join(.sheetEntry(e.id), .port(e.portID)) }
        // Same-name ports connect within a sheet. Power ports connect across all sheets.
        var portNames: [String: ECADWireEnd] = [:]
        for port in document.ports {
            let key = port.scope == .globalPower ? "global:" + port.name : "\(port.sheetID):" + port.name
            if let other = portNames[key] { graph.join(.port(port.id), other) }
            else { portNames[key] = .port(port.id) }
        }
        var labelNames: [String: ECADWireEnd] = [:]
        for label in document.labels {
            try require(sheetOf(label.endpoint) == label.sheetID && sheets[label.sheetID] != nil &&
                        !label.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Invalid net label.")
            let key = "\(label.sheetID):" + label.name
            if let other = labelNames[key] { graph.join(label.endpoint, other) }
            else { labelNames[key] = label.endpoint }
            // A label and a port with the same name on a sheet share connectivity.
            if let port = portNames[key] { graph.join(label.endpoint, port) }
        }
        let buses = Dictionary(uniqueKeysWithValues: document.buses.map { ($0.id, $0) })
        for bus in document.buses {
            try require(sheets[bus.sheetID] != nil && !bus.name.isEmpty && bus.points.count >= 2 &&
                        bus.points.allSatisfy(finite), "Invalid bus.")
        }
        for entry in document.busEntries {
            guard let bus = buses[entry.busID], sheetOf(entry.endpoint) == bus.sheetID else {
                throw ECADValidationError("Bus entry must connect to an endpoint on its bus sheet.")
            }
            try require(!entry.signal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && finite(entry.position),
                        "Invalid bus entry.")
            let key = "\(bus.sheetID):" + entry.signal
            if let other = labelNames[key] { graph.join(entry.endpoint, other) }
            else { labelNames[key] = entry.endpoint }
            if let port = portNames[key] { graph.join(entry.endpoint, port) }
        }
        var groups: [ECADWireEnd: Set<PinReference>] = [:]
        for pin in allPins { groups[graph.root(.pin(pin)), default: []].insert(pin) }
        var names: [ECADWireEnd: [String]] = [:]
        for label in document.labels {
            let path = sheetPath(label.sheetID)
            let prefix = path.isEmpty ? "" : path + "/"
            names[graph.root(label.endpoint), default: []].append(prefix + label.name)
        }
        for entry in document.busEntries {
            guard let bus = buses[entry.busID] else { continue }
            let path = sheetPath(bus.sheetID)
            names[graph.root(entry.endpoint), default: []].append(path.isEmpty ? entry.signal : path + "/" + entry.signal)
        }
        for port in document.ports where port.scope == .globalPower {
            names[graph.root(.port(port.id)), default: []].append(port.name)
        }
        var nets: [String: ECADNet] = [:], netByPin: [PinReference: String] = [:]
        for (root, pins) in groups.sorted(by: { ($0.value.min()!) < ($1.value.min()!) }) {
            let aliases = Array(Set(names[root] ?? [])).sorted()
            let first = pins.min()!
            var name = aliases.first ?? "N$\(first.componentID.uuidString).\(first.pinNumber)"
            if nets[name] != nil { name += "@\(first.componentID.uuidString).\(first.pinNumber)" }
            if aliases.count > 1 { warnings.append("Connected net has multiple names: \(aliases.joined(separator: ", ")).") }
            nets[name] = ECADNet(name: name, pins: pins)
            for pin in pins { netByPin[pin] = name }
            if pins.count == 1, aliases.isEmpty, let c = components[first.componentID],
               c.symbol.pins.first(where: { $0.pinNumber == first.pinNumber })?.electricalType == .input {
                warnings.append("Unconnected input \(c.designator).\(first.pinNumber).")
            }
        }
        for (id, placement) in document.placements {
            try require(components[id] != nil && finite(placement.position) && placement.rotation.isFinite, "Invalid PCB placement.")
        }
        for trace in document.traces {
            try require(allPins.contains(trace.anchor) && trace.connectedPins.allSatisfy(allPins.contains) &&
                        trace.width.isFinite && trace.width > 0 && trace.width <= 1000 &&
                        trace.points.count >= 2 && trace.points.allSatisfy(finite) &&
                        board.copperLayers.contains(trace.layer), "Invalid copper trace.")
            let pins = [trace.anchor] + trace.connectedPins
            if !pins.allSatisfy({ netByPin[$0] == netByPin[trace.anchor] && document.placements[$0.componentID] != nil }) {
                warnings.append("Trace \(trace.id) no longer matches placed pins on one net.")
            }
        }
        for via in document.vias {
            try require(allPins.contains(via.anchor) && finite(via.position) && via.diameter.isFinite &&
                        via.drill.isFinite && via.drill > 0 && via.diameter > via.drill, "Invalid via.")
        }
        for pour in document.pours {
            try require(allPins.contains(pour.anchor) && board.copperLayers.contains(pour.layer) &&
                        ECADGeometry.validPolygon(pour.boundary) && pour.clearance.isFinite && pour.clearance > 0,
                        "Invalid copper pour.")
        }
        for note in document.textNotes {
            let text = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            try require(sheets[note.sheetID] != nil && finite(note.position) &&
                        !text.isEmpty && text.count <= 2000, "Invalid schematic text note.")
        }
        for keepout in document.keepouts {
            try require(board.copperLayers.contains(keepout.layer) && ECADGeometry.validPolygon(keepout.boundary),
                        "Keepout must be a simple polygon on a copper layer.")
        }
        for dimension in document.dimensions {
            try require(finite(dimension.start) && finite(dimension.end) &&
                        dimension.length > 0.000001 && dimension.length <= 100_000, "Invalid PCB dimension.")
        }
        var routed = DisjointSet<PinReference>()
        for (a,b) in CopperConnectivity.connections(document: document,netByPin: netByPin) { routed.join(a,b) }
        for trace in document.traces {
            for pin in trace.connectedPins where routed.root(pin) != routed.root(trace.anchor) {
                warnings.append("Trace \(trace.id) does not physically connect to \(pin.pinNumber).")
            }
        }
        func position(_ pin: PinReference) -> ECADPoint? {
            guard let c = components[pin.componentID], let placement = document.placements[c.id] else { return nil }
            let numbers = c.padNumbers(for: pin.pinNumber)
            guard let pad = c.footprint.pads.first(where: { numbers.contains($0.padNumber) }) else { return nil }
            return placement.world(pad.position)
        }
        // Prim's algorithm connects the remaining routed groups with short airwires.
        var airwires: [ECADAirwire] = []
        for net in nets.values.sorted(by: { $0.name < $1.name }) {
            let pins = net.pins.sorted()
            guard pins.count > 1 else { continue }
            var visited: Set<PinReference> = []
            var best: [PinReference: (Double, PinReference)] = [:]
            func visitGroup(_ pin: PinReference) -> [PinReference] {
                let root = routed.root(pin)
                return pins.filter { !visited.contains($0) && routed.root($0) == root }
            }
            func add(_ pin: PinReference) {
                let group = visitGroup(pin)
                visited.formUnion(group)
                for source in group {
                    for target in pins where !visited.contains(target) {
                        let a = position(source), b = position(target)
                        let distance = (a != nil && b != nil) ? hypot(a!.x-b!.x, a!.y-b!.y) : Double.greatestFiniteMagnitude
                        if best[target] == nil || distance < best[target]!.0 { best[target] = (distance, source) }
                    }
                }
            }
            add(pins[0])
            while visited.count < pins.count {
                guard let next = pins.filter({ !visited.contains($0) && best[$0] != nil }).min(by: {
                    let a = best[$0]!.0, b = best[$1]!.0
                    return a == b ? $0 < $1 : a < b
                }), let edge = best[next] else { break }
                airwires.append(ECADAirwire(from: edge.1, to: next, start: position(edge.1), end: position(next)))
                add(next)
            }
        }
        return ECADSnapshot(document: document, nets: nets, airwires: airwires,
                            unplacedComponents: Set(components.keys).subtracting(document.placements.keys),
                            warnings: warnings.sorted(),
                            netRules: ECADRules.rules(for: nets.keys, board: board))
    }
}

/// Mutations are validated and resolved before publishing a new snapshot.
@Observable @MainActor public final class ECADProjectStore {
    public private(set) var snapshot: ECADSnapshot
    public private(set) var probe: ECADProbe?
    private var undoStack: [ECADDocument] = []
    private var redoStack: [ECADDocument] = []
    public init(document: ECADDocument = .init()) throws {
        snapshot = try ECADResolver.resolve(document)
    }
    public var document: ECADDocument { snapshot.document }
    public var components: [ECADComponent] { document.components }
    public var wires: [ECADWire] { document.wires }
    public var traces: [ECADTrace] { document.traces }
    public var nets: [String: ECADNet] { snapshot.nets }
    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }

    public func replaceDocument(_ document: ECADDocument) throws {
        let resolved = try ECADResolver.resolve(document)
        undoStack.removeAll(); redoStack.removeAll(); probe = nil
        snapshot = resolved
    }
    public func update(_ edit: (inout ECADDocument) throws -> Void) throws {
        var next = document
        try edit(&next)
        guard next != document else { return }
        let resolved = try ECADResolver.resolve(next)
        undoStack.append(document)
        redoStack.removeAll()
        snapshot = resolved
        refreshProbe()
    }
    public func undo() throws {
        guard let previous = undoStack.last else { return }
        let resolved = try ECADResolver.resolve(previous)
        undoStack.removeLast(); redoStack.append(document); snapshot = resolved; refreshProbe()
    }
    public func redo() throws {
        guard let next = redoStack.last else { return }
        let resolved = try ECADResolver.resolve(next)
        redoStack.removeLast(); undoStack.append(document); snapshot = resolved; refreshProbe()
    }
    public func select(_ target: ECADProbeTarget?, from source: ECADView) {
        guard let target else { probe = nil; return }
        var pins = Set<PinReference>(), ids = Set<UUID>(), sheet: UUID?
        switch target {
        case let .component(id):
            guard let c = components.first(where: { $0.id == id }) else { probe = nil; return }
            ids.insert(id); sheet = c.sheetID
        case let .net(name):
            guard let net = nets[name] else { probe = nil; return }
            pins = net.pins; ids = Set(pins.map(\.componentID))
        case let .pin(pin):
            guard let c = components.first(where: { $0.id == pin.componentID }),
                  c.symbol.pins.contains(where: { $0.pinNumber == pin.pinNumber }) else { probe = nil; return }
            pins.insert(pin); ids.insert(c.id); sheet = c.sheetID
        }
        if sheet == nil {
            let sheets = Set(components.filter { ids.contains($0.id) }.map(\.sheetID))
            if sheets.count == 1 { sheet = sheets.first }
        }
        var schematicCenter: ECADPoint?
        if let sheet {
            let points: [ECADPoint]
            if pins.isEmpty {
                points = components.filter { ids.contains($0.id) && $0.sheetID == sheet }.map(\.schematicPosition)
            } else {
                points = pins.sorted().compactMap { pin in
                    guard let c = components.first(where: { $0.id == pin.componentID && $0.sheetID == sheet }),
                          let p = c.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber }) else { return nil }
                    return c.schematicWorld(p.position)
                }
            }
            if !points.isEmpty {
                schematicCenter = ECADPoint(x: points.map(\.x).reduce(0,+)/Double(points.count),
                                            y: points.map(\.y).reduce(0,+)/Double(points.count))
            }
        }
        let positions = components.filter { ids.contains($0.id) }.compactMap { document.placements[$0.id]?.position }
        let center: ECADPoint? = positions.isEmpty ? nil : ECADPoint(x: positions.map(\.x).reduce(0,+)/Double(positions.count),
                                                                 y: positions.map(\.y).reduce(0,+)/Double(positions.count))
        probe = ECADProbe(target: target, source: source, sheetID: sheet, componentIDs: ids, pins: pins,
                          schematicCenter: schematicCenter, pcbCenter: center)
    }
    private func refreshProbe() {
        if let probe { select(probe.target, from: probe.source) }
    }
}
