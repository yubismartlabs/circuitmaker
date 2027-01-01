import Foundation

/// The logical state of one component as captured by a synchronization baseline.
public struct ECADSyncComponent: Codable, Equatable, Sendable {
    public var id: UUID
    public var designator: String
    public var value: String
    public var footprint: PCBFootprint
    public var pinToPadNumbers: [String: [String]]
    public var pinNumbers: [String]
    public var sheetID: UUID
    public init(id: UUID, designator: String, value: String, footprint: PCBFootprint,
                pinToPadNumbers: [String: [String]], pinNumbers: [String], sheetID: UUID) {
        self.id = id; self.designator = designator; self.value = value
        self.footprint = footprint; self.pinToPadNumbers = pinToPadNumbers
        self.pinNumbers = pinNumbers; self.sheetID = sheetID
    }
}

/// Logical components and named net membership at the last schematic → PCB synchronization.
public struct ECADSyncBaseline: Codable, Equatable, Sendable {
    public var components: [UUID: ECADSyncComponent]
    public var nets: [String: Set<PinReference>]
    public init(components: [UUID: ECADSyncComponent] = [:], nets: [String: Set<PinReference>] = [:]) {
        self.components = components; self.nets = nets
    }
}

public struct ECADSyncComponentChange: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var designator: String
    public var value: String
    public var notes: [String]
    public var footprintChanged: Bool
    public init(id: UUID, designator: String, value: String, notes: [String], footprintChanged: Bool = false) {
        self.id = id; self.designator = designator; self.value = value
        self.notes = notes; self.footprintChanged = footprintChanged
    }
}

public struct ECADSyncNetChange: Identifiable, Equatable, Sendable {
    public var name: String
    public var addedPins: [PinReference]
    public var removedPins: [PinReference]
    public var id: String { name }
    public init(name: String, addedPins: [PinReference] = [], removedPins: [PinReference] = []) {
        self.name = name; self.addedPins = addedPins; self.removedPins = removedPins
    }
}

public enum ECADSyncConflictKind: String, Codable, Sendable {
    case footprintChange, netChange, staleConnection
}

/// A review item where a logical change interacts with existing PCB copper or connections.
public struct ECADSyncConflict: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: ECADSyncConflictKind
    public var message: String
    public var componentID: UUID?
    public var netName: String?
    public init(id: String, kind: ECADSyncConflictKind, message: String,
                componentID: UUID? = nil, netName: String? = nil) {
        self.id = id; self.kind = kind; self.message = message
        self.componentID = componentID; self.netName = netName
    }
}

public struct ECADSyncPlan: Equatable, Sendable {
    public var addedComponents: [ECADSyncComponentChange]
    public var removedComponents: [ECADSyncComponentChange]
    public var modifiedComponents: [ECADSyncComponentChange]
    public var addedNets: [ECADSyncNetChange]
    public var removedNets: [ECADSyncNetChange]
    public var changedNets: [ECADSyncNetChange]
    public var conflicts: [ECADSyncConflict]

    public init(addedComponents: [ECADSyncComponentChange] = [], removedComponents: [ECADSyncComponentChange] = [],
                modifiedComponents: [ECADSyncComponentChange] = [], addedNets: [ECADSyncNetChange] = [],
                removedNets: [ECADSyncNetChange] = [], changedNets: [ECADSyncNetChange] = [],
                conflicts: [ECADSyncConflict] = []) {
        self.addedComponents = addedComponents; self.removedComponents = removedComponents
        self.modifiedComponents = modifiedComponents; self.addedNets = addedNets
        self.removedNets = removedNets; self.changedNets = changedNets; self.conflicts = conflicts
    }

    public var componentChangeCount: Int {
        addedComponents.count + removedComponents.count + modifiedComponents.count
    }
    public var netChangeCount: Int { addedNets.count + removedNets.count + changedNets.count }
    public var hasLogicalChanges: Bool { componentChangeCount + netChangeCount > 0 }
    public var hasChanges: Bool { hasLogicalChanges || !conflicts.isEmpty }
    public var isEmpty: Bool { !hasChanges }
    public var totalCount: Int { componentChangeCount + netChangeCount + conflicts.count }
}

public struct ECADSyncApplication: Equatable, Sendable {
    public var document: ECADDocument
    public var baseline: ECADSyncBaseline
    public var plan: ECADSyncPlan
    public var removedConnections: Int
    public init(document: ECADDocument, baseline: ECADSyncBaseline, plan: ECADSyncPlan, removedConnections: Int) {
        self.document = document; self.baseline = baseline; self.plan = plan
        self.removedConnections = removedConnections
    }
}

public enum ECADSyncEngine {
    public static func baseline(document: ECADDocument, snapshot: ECADSnapshot) -> ECADSyncBaseline {
        var components: [UUID: ECADSyncComponent] = [:]
        for c in document.components {
            components[c.id] = ECADSyncComponent(
                id: c.id, designator: c.designator, value: c.value, footprint: c.footprint,
                pinToPadNumbers: c.pinToPadNumbers, pinNumbers: c.symbol.pins.map(\.pinNumber),
                sheetID: c.sheetID
            )
        }
        var nets: [String: Set<PinReference>] = [:]
        for (name, net) in snapshot.nets { nets[name] = net.pins }
        return ECADSyncBaseline(components: components, nets: nets)
    }

    public static func baseline(document: ECADDocument) throws -> ECADSyncBaseline {
        let snapshot = try ECADResolver.resolve(document)
        return baseline(document: snapshot.document, snapshot: snapshot)
    }

    public static func plan(snapshot: ECADSnapshot, baseline: ECADSyncBaseline) -> ECADSyncPlan {
        let document = snapshot.document
        let current = Self.baseline(document: document, snapshot: snapshot)
        let name = Dictionary(uniqueKeysWithValues: document.components.map { ($0.id, $0.designator) })

        func order(_ a: ECADSyncComponentChange, _ b: ECADSyncComponentChange) -> Bool {
            let x = a.designator.uppercased(), y = b.designator.uppercased()
            if x != y { return x < y }
            return a.id.uuidString < b.id.uuidString
        }

        var added: [ECADSyncComponentChange] = []
        var removed: [ECADSyncComponentChange] = []
        var modified: [ECADSyncComponentChange] = []
        for (id, new) in current.components {
            guard let old = baseline.components[id] else {
                let detail = new.value.isEmpty ? "Added \(new.designator)." : "Added \(new.designator) (\(new.value))."
                added.append(.init(id: id, designator: new.designator, value: new.value, notes: [detail]))
                continue
            }
            var notes: [String] = []
            var footprintChanged = false
            if old.designator != new.designator {
                notes.append("Designator \(old.designator) → \(new.designator)")
            }
            if old.value != new.value {
                notes.append("Value \(old.value.isEmpty ? "(empty)" : old.value) → \(new.value.isEmpty ? "(empty)" : new.value)")
            }
            if old.footprint != new.footprint {
                footprintChanged = true
                let oldPads = old.footprint.pads.count, newPads = new.footprint.pads.count
                notes.append(oldPads == newPads ? "Footprint changed" : "Footprint changed (\(oldPads) → \(newPads) pads)")
            }
            if old.pinNumbers != new.pinNumbers { notes.append("Symbol pins changed") }
            if old.pinToPadNumbers != new.pinToPadNumbers { notes.append("Pin-to-pad mapping changed") }
            if old.sheetID != new.sheetID { notes.append("Moved to another sheet") }
            if !notes.isEmpty {
                modified.append(.init(id: id, designator: new.designator, value: new.value,
                                      notes: notes, footprintChanged: footprintChanged))
            }
        }
        for (id, old) in baseline.components where current.components[id] == nil {
            let detail = old.value.isEmpty ? "Removed \(old.designator)." : "Removed \(old.designator) (\(old.value))."
            removed.append(.init(id: id, designator: old.designator, value: old.value, notes: [detail]))
        }
        added.sort(by: order); removed.sort(by: order); modified.sort(by: order)

        var addedNets: [ECADSyncNetChange] = []
        var removedNets: [ECADSyncNetChange] = []
        var changedNets: [ECADSyncNetChange] = []
        for name in current.nets.keys.sorted() where baseline.nets[name] == nil {
            addedNets.append(.init(name: name, addedPins: (current.nets[name] ?? []).sorted()))
        }
        for name in baseline.nets.keys.sorted() where current.nets[name] == nil {
            removedNets.append(.init(name: name, removedPins: (baseline.nets[name] ?? []).sorted()))
        }
        for name in current.nets.keys.sorted() {
            guard let old = baseline.nets[name], let new = current.nets[name], old != new else { continue }
            changedNets.append(.init(name: name, addedPins: new.subtracting(old).sorted(),
                                     removedPins: old.subtracting(new).sorted()))
        }

        var conflicts: [ECADSyncConflict] = []
        let routedPins = routedPins(in: document)
        for change in modified where change.footprintChanged {
            let hasCopper = document.traces.contains {
                $0.anchor.componentID == change.id || $0.connectedPins.contains { $0.componentID == change.id }
            } || document.vias.contains { $0.anchor.componentID == change.id }
              || document.pours.contains { $0.anchor.componentID == change.id }
            guard hasCopper else { continue }
            conflicts.append(.init(
                id: "footprint:\(change.id.uuidString)", kind: .footprintChange,
                message: "Footprint of \(change.designator) changed while copper is routed to it; review the pad mapping and routing.",
                componentID: change.id
            ))
        }
        let netChanges = addedNets.map { ($0, "New net \($0.name) includes routed pins; review copper connections.") }
            + removedNets.map { ($0, "Net \($0.name) was removed from the schematic while routed copper exists.") }
            + changedNets.map { ($0, "Net \($0.name) changed after routing; review copper connections.") }
        for (change, message) in netChanges {
            let pins = Set(change.addedPins).union(change.removedPins)
            guard !pins.isDisjoint(with: routedPins) else { continue }
            conflicts.append(.init(id: "net:\(change.name)", kind: .netChange, message: message, netName: change.name))
        }
        var netByPin: [PinReference: String] = [:]
        for (netName, net) in snapshot.nets { for pin in net.pins { netByPin[pin] = netName } }
        for trace in document.traces.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            let anchorNet = netByPin[trace.anchor]
            for pin in trace.connectedPins.sorted() {
                let sameNet = anchorNet != nil && netByPin[pin] == anchorNet
                guard !sameNet || document.placements[pin.componentID] == nil else { continue }
                let label = "\(name[pin.componentID] ?? pin.componentID.uuidString).\(pin.pinNumber)"
                conflicts.append(.init(
                    id: "stale:\(trace.id.uuidString):\(pin.componentID.uuidString).\(pin.pinNumber)",
                    kind: .staleConnection,
                    message: "Trace connection to \(label) is no longer valid on the current net.",
                    componentID: pin.componentID, netName: anchorNet
                ))
            }
        }

        return ECADSyncPlan(
            addedComponents: added, removedComponents: removed, modifiedComponents: modified,
            addedNets: addedNets, removedNets: removedNets, changedNets: changedNets,
            conflicts: conflicts
        )
    }

    /// Applies schematic changes to the board while preserving placement and routing.
    /// Only stale logical `connectedPins` entries are removed so the router and DRC
    /// operate on the real copper connectivity.
    public static func apply(snapshot: ECADSnapshot, baseline: ECADSyncBaseline) throws -> ECADSyncApplication {
        let plan = plan(snapshot: snapshot, baseline: baseline)
        var document = snapshot.document
        var netByPin: [PinReference: String] = [:]
        for (netName, net) in snapshot.nets { for pin in net.pins { netByPin[pin] = netName } }
        var removed = 0
        for i in document.traces.indices {
            let anchorNet = netByPin[document.traces[i].anchor]
            let before = document.traces[i].connectedPins
            let kept = before.filter { pin in
                guard document.placements[pin.componentID] != nil,
                      let anchorNet, let pinNet = netByPin[pin] else { return false }
                return anchorNet == pinNet
            }
            if kept != before {
                removed += before.count - kept.count
                document.traces[i].connectedPins = kept
            }
        }
        let resolved = try ECADResolver.resolve(document)
        let newBaseline = Self.baseline(document: resolved.document, snapshot: resolved)
        return ECADSyncApplication(document: resolved.document, baseline: newBaseline,
                                   plan: plan, removedConnections: removed)
    }

    private static func routedPins(in document: ECADDocument) -> Set<PinReference> {
        var pins = Set<PinReference>()
        for trace in document.traces {
            pins.insert(trace.anchor)
            pins.formUnion(trace.connectedPins)
        }
        for via in document.vias { pins.insert(via.anchor) }
        for pour in document.pours { pins.insert(pour.anchor) }
        return pins
    }
}
