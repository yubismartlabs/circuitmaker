import Foundation
import ECADCore

@MainActor enum ECADActions {
    static func rotate(_ id: UUID, store: ECADProjectStore) throws {
        try rotate([id], store: store)
    }
    /// Rotates every selected component by 90° as a single undoable update.
    static func rotate(_ ids: Set<UUID>, store: ECADProjectStore) throws {
        guard !ids.isEmpty else { return }
        try store.update { d in
            var changed = false
            for i in d.components.indices where ids.contains(d.components[i].id) {
                d.components[i].schematicRotation = (d.components[i].schematicRotation + 90).truncatingRemainder(dividingBy: 360)
                changed = true
            }
            if changed { repairRoutes(&d) }
        }
    }
    static func repairRoutes(_ d: inout ECADDocument) {
        let routed = ECADCanvasGeometry.routedPaths(in: d)
        for i in d.wires.indices where !d.wires[i].points.isEmpty {
            if let path = routed[d.wires[i].id], path.count >= 2 {
                d.wires[i].points = Array(path.dropFirst().dropLast())
            }
        }
    }
    static func duplicate(_ id: UUID, store: ECADProjectStore) throws -> UUID? {
        try duplicate([id], store: store).first
    }
    /// Duplicates components in one undoable update, offsetting each copy and allocating unique designators.
    static func duplicate(_ ids: [UUID], store: ECADProjectStore) throws -> [UUID] {
        let ordered = ids.filter { id in store.components.contains(where: { $0.id == id }) }
        guard !ordered.isEmpty else { return [] }
        var created: [UUID] = []
        try store.update { d in
            var used = Set(d.components.map { $0.designator.uppercased() })
            for id in ordered {
                guard var c = d.components.first(where: { $0.id == id }) else { continue }
                c.id = UUID(); c.schematicPosition.x += 5.08; c.schematicPosition.y += 5.08
                let prefix = String(c.designator.reversed().drop(while: { $0.isNumber }).reversed())
                var n = 1
                while used.contains((prefix + String(n)).uppercased()) { n += 1 }
                c.designator = prefix + String(n)
                used.insert(c.designator.uppercased())
                d.components.append(c)
                created.append(c.id)
            }
        }
        return created
    }
    static func removeSheet(_ id: UUID, store: ECADProjectStore) throws {
        guard id != ECADSheet.rootID else { return }
        try store.update { d in
            var removed: Set<UUID> = [id]
            var changed = true
            while changed {
                let before = removed.count
                for s in d.sheets where s.parentID.map(removed.contains) == true { removed.insert(s.id) }
                changed = removed.count != before
            }
            let components = Set(d.components.filter { removed.contains($0.sheetID) }.map(\.id))
            let junctions = Set(d.junctions.filter { removed.contains($0.sheetID) }.map(\.id))
            let ports = Set(d.ports.filter { removed.contains($0.sheetID) }.map(\.id))
            let entries = Set(d.sheetEntries.filter { removed.contains($0.childSheetID) || ports.contains($0.portID) }.map(\.id))
            let buses = Set(d.buses.filter { removed.contains($0.sheetID) }.map(\.id))
            func gone(_ e: ECADWireEnd) -> Bool {
                switch e {
                case let .pin(p): return components.contains(p.componentID)
                case let .junction(j): return junctions.contains(j)
                case let .port(p): return ports.contains(p)
                case let .sheetEntry(e): return entries.contains(e)
                }
            }
            d.sheets.removeAll { removed.contains($0.id) }
            d.components.removeAll { components.contains($0.id) }
            d.junctions.removeAll { junctions.contains($0.id) }
            d.ports.removeAll { ports.contains($0.id) }
            d.sheetEntries.removeAll { entries.contains($0.id) }
            d.buses.removeAll { buses.contains($0.id) }
            d.busEntries.removeAll { buses.contains($0.busID) || gone($0.endpoint) }
            d.wires.removeAll { gone($0.from) || gone($0.to) }
            d.labels.removeAll { removed.contains($0.sheetID) || gone($0.endpoint) }
            d.traces.removeAll { components.contains($0.anchor.componentID) || $0.connectedPins.contains { components.contains($0.componentID) } }
            d.vias.removeAll { components.contains($0.anchor.componentID) }
            d.pours.removeAll { components.contains($0.anchor.componentID) }
            for c in components { d.placements.removeValue(forKey: c) }
        }
    }
    /// Deterministically reassigns designators per prefix (R1, R2, …) in one undoable update.
    /// Existing numbering order is preserved; duplicate or missing numbers are resolved.
    static func annotate(store: ECADProjectStore) throws {
        try store.update { d in
            func split(_ designator: String) -> (prefix: String, number: Int?) {
                let trimmed = designator.trimmingCharacters(in: .whitespacesAndNewlines)
                let prefix = String(trimmed.reversed().drop(while: { $0.isNumber }).reversed())
                let digits = String(trimmed.dropFirst(prefix.count))
                return (prefix.isEmpty ? "U" : prefix, Int(digits))
            }
            var groups: [String: [(id: UUID, number: Int?, designator: String)]] = [:]
            for c in d.components {
                let parts = split(c.designator)
                groups[parts.prefix, default: []].append((c.id, parts.number, c.designator))
            }
            var assigned: [UUID: String] = [:]
            for (prefix, items) in groups {
                let sorted = items.sorted { a, b in
                    let an = a.number ?? Int.max, bn = b.number ?? Int.max
                    if an != bn { return an < bn }
                    if a.designator != b.designator { return a.designator < b.designator }
                    return a.id.uuidString < b.id.uuidString
                }
                for (index, item) in sorted.enumerated() { assigned[item.id] = prefix + String(index + 1) }
            }
            for i in d.components.indices {
                if let designator = assigned[d.components[i].id] { d.components[i].designator = designator }
            }
        }
    }
    /// Deletes selected schematic items in a single undoable update. Sheets are handled separately.
    static func delete(_ items: Set<SchematicSelection>, store: ECADProjectStore) throws {
        guard !items.isEmpty else { return }
        try store.update { d in
            func removeEndpoints(_ removed: Set<ECADWireEnd>) {
                d.wires.removeAll { removed.contains($0.from) || removed.contains($0.to) }
                d.labels.removeAll { removed.contains($0.endpoint) }
                d.busEntries.removeAll { removed.contains($0.endpoint) }
            }
            var removedEnds = Set<ECADWireEnd>()
            var removedComponents = Set<UUID>()
            var removedPorts = Set<UUID>()
            var removedBuses = Set<UUID>()
            for item in items {
                switch item {
                case let .component(id): removedComponents.insert(id)
                case let .junction(id):
                    removedEnds.insert(.junction(id)); d.junctions.removeAll { $0.id == id }
                case let .port(id):
                    let entries = d.sheetEntries.filter { $0.portID == id }.map(\.id)
                    removedEnds.insert(.port(id)); removedEnds.formUnion(entries.map { .sheetEntry($0) })
                    removedPorts.insert(id)
                case let .wire(id): d.wires.removeAll { $0.id == id }
                case let .label(id): d.labels.removeAll { $0.id == id }
                case let .bus(id):
                    removedBuses.insert(id)
                    d.busEntries.removeAll { $0.busID == id }; d.buses.removeAll { $0.id == id }
                case let .busEntry(id): d.busEntries.removeAll { $0.id == id }
                case let .textNote(id): d.textNotes.removeAll { $0.id == id }
                case let .pin(pin): removedEnds.insert(.pin(pin))
                case .sheet: break
                }
            }
            for c in d.components where removedComponents.contains(c.id) {
                for pin in c.symbol.pins { removedEnds.insert(.pin(PinReference(c.id, pin.pinNumber))) }
            }
            if !removedComponents.isEmpty {
                removeEndpoints(removedEnds)
                d.components.removeAll { removedComponents.contains($0.id) }
                for id in removedComponents {
                    d.placements.removeValue(forKey: id)
                    d.traces.removeAll { $0.anchor.componentID == id || $0.connectedPins.contains { $0.componentID == id } }
                    d.vias.removeAll { $0.anchor.componentID == id }
                    d.pours.removeAll { $0.anchor.componentID == id }
                }
                // Labels and entries attached to removed components are cleared.
                d.busEntries.removeAll { entry in
                    if case let .pin(pin) = entry.endpoint { return removedComponents.contains(pin.componentID) }
                    return false
                }
            } else if !removedEnds.isEmpty {
                removeEndpoints(removedEnds)
            }
            if !removedPorts.isEmpty {
                d.ports.removeAll { removedPorts.contains($0.id) }
                d.sheetEntries.removeAll { removedPorts.contains($0.portID) }
            }
            if !removedBuses.isEmpty {
                d.buses.removeAll { removedBuses.contains($0.id) }
                d.busEntries.removeAll { removedBuses.contains($0.busID) }
            }
        }
    }
}
