import Foundation

public struct ECADIssue: Identifiable, Equatable, Sendable {
    public var id: String
    public var message: String
    public var pin: PinReference?
    public var sheetID: UUID?
    public init(id: String, message: String, pin: PinReference?, sheetID: UUID?) {
        self.id = id; self.message = message; self.pin = pin; self.sheetID = sheetID
    }
}

public enum ECADERC {
    /// Checks the resolved netlist. Issues identify a pin when the canvas can underline it.
    public static func check(_ snapshot: ECADSnapshot) -> [ECADIssue] {
        let components = Dictionary(uniqueKeysWithValues: snapshot.document.components.map { ($0.id, $0) })
        var issues: [ECADIssue] = []
        func add(_ id: String, _ message: String, _ pin: PinReference?, _ sheet: UUID?) {
            issues.append(ECADIssue(id: id, message: message, pin: pin, sheetID: sheet))
        }
        for group in Dictionary(grouping: snapshot.document.components, by: { $0.designator.uppercased() }).values where group.count > 1 {
            for c in group {
                add("duplicate:" + c.id.uuidString, "Duplicate designator \(c.designator).", nil, c.sheetID)
            }
        }
        for net in snapshot.nets.values.sorted(by: { $0.name < $1.name }) {
            let typed = net.pins.sorted().compactMap { pin -> (PinReference, ECADComponent, ElectricalType)? in
                guard let c = components[pin.componentID],
                      let p = c.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber }) else { return nil }
                return (pin, c, p.electricalType)
            }
            if typed.count == 1, let (pin, c, type) = typed.first, type == .input,
               net.name.hasPrefix("N$") {
                add("floating:" + c.id.uuidString + ":" + pin.pinNumber,
                    "Floating input \(c.designator).\(pin.pinNumber).", pin, c.sheetID)
            }
            let outputs = typed.filter { $0.2 == .output }
            if outputs.count > 1 {
                for (pin, c, _) in outputs {
                    add("outputs:" + c.id.uuidString + ":" + pin.pinNumber,
                        "Multiple driven outputs on \(net.name).", pin, c.sheetID)
                }
            }
            for (pin, c, type) in typed where type == .noConnect && typed.count > 1 {
                add("nc:" + c.id.uuidString + ":" + pin.pinNumber,
                    "No-connect pin \(c.designator).\(pin.pinNumber) is wired.", pin, c.sheetID)
            }
        }
        for (index, warning) in snapshot.warnings.enumerated()
            where !warning.hasPrefix("Unconnected input") && !warning.hasPrefix("Duplicate designator") {
            add("model:\(index):" + warning, warning, nil, nil)
        }
        return issues.sorted { $0.id < $1.id }
    }
}
