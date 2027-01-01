import SwiftUI
import UniformTypeIdentifiers

enum CircuitPlacement {
    static let rows = ["plus", "minus", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "plus2", "minus2"]

    static func place(_ id: String, at target: CGPoint, in circuit: inout Circuit, grid: Bool) {
        guard let index = circuit.parts.firstIndex(where: { $0.id == id }) else { return }
        let original = circuit.parts[index]
        var position = target
        if grid {
            position.x = (position.x / 10).rounded() * 10
            position.y = (position.y / 10).rounded() * 10
        }
        let dx = position.x - original.x, dy = position.y - original.y
        circuit.parts[index].x = position.x
        circuit.parts[index].y = position.y
        if original.kind == .breadboard {
            let attached = Set(circuit.wires.filter {
                $0.color == "socket" && $0.to.hasPrefix(id + ":hole:")
            }.compactMap { $0.from.split(separator: ":").first.map(String.init) })
            for i in circuit.parts.indices where attached.contains(circuit.parts[i].id) {
                circuit.parts[i].x += dx; circuit.parts[i].y += dy
            }
            return
        }
        circuit.wires.removeAll { $0.color == "socket" && $0.from.hasPrefix(id + ":") }
        guard [.led, .resistor, .button, .buzzer, .pot, .rgb, .custom].contains(original.kind) else { return }
        let occupied = Set(circuit.wires.filter { $0.color == "socket" }.map(\.to))
        var holes: [(String, CGPoint)] = []
        for board in circuit.parts where board.kind == .breadboard {
            for row in rows {
                for number in 1...30 {
                    let key = board.id + ":hole:" + row + String(number)
                    if !occupied.contains(key) { holes.append((key, board.world(board.hole(row, number)))) }
                }
            }
        }
        let part = circuit.parts[index]
        let pins = part.pins.compactMap { pin -> (String, CGPoint)? in
            guard let local = part.localPin(pin) else { return nil }
            return (pin, part.world(local))
        }
        var best = 8.0
        var correction: CGPoint?
        for (_, pin) in pins {
            for (_, hole) in holes {
                let distance = hypot(pin.x - hole.x, pin.y - hole.y)
                if distance < best {
                    best = distance
                    correction = CGPoint(x: hole.x - pin.x, y: hole.y - pin.y)
                }
            }
        }
        guard let correction else { return }
        circuit.parts[index].x += correction.x
        circuit.parts[index].y += correction.y
        var used = Set<String>()
        for (pin, point) in pins {
            let moved = CGPoint(x: point.x + correction.x, y: point.y + correction.y)
            if let match = holes.filter({ !used.contains($0.0) }).min(by: {
                hypot($0.1.x - moved.x, $0.1.y - moved.y) < hypot($1.1.x - moved.x, $1.1.y - moved.y)
            }), hypot(match.1.x - moved.x, match.1.y - moved.y) < 3.2 {
                used.insert(match.0)
                circuit.wires.append(Wire(from: part.endpoint(pin), to: match.0, color: "socket"))
            }
        }
    }
}

enum ComponentDrag {
    static let type = UTType(exportedAs: "app.circuitmaker.component")
    static func provider(_ kind: PartKind) -> NSItemProvider {
        provider(text: kind.rawValue)
    }
    static func provider(reference: ComponentReference) -> NSItemProvider {
        provider(text: "custom:" + reference.hash)
    }
    private static func provider(text: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(Data(text.utf8), nil)
            return nil
        }
        return provider
    }
}

struct ComponentDropDelegate: DropDelegate {
    @ObservedObject var model: Workspace
    @Binding var location: CGPoint?
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [ComponentDrag.type]) }
    private func world(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - model.pan.width) / model.zoom, y: (point.y - model.pan.height) / model.zoom)
    }
    func dropEntered(info: DropInfo) { location = world(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        location = world(info.location)
        return DropProposal(operation: .copy)
    }
    func dropExited(info: DropInfo) { location = nil }
    func performDrop(info: DropInfo) -> Bool {
        let point = world(info.location)
        location = nil
        guard let provider = info.itemProviders(for: [ComponentDrag.type]).first else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: ComponentDrag.type.identifier) { data, _ in
            guard let data, let name = String(data: data, encoding: .utf8) else { return }
            DispatchQueue.main.async {
                if name.hasPrefix("custom:"),
                   let def = model.customComponents.first(where: { $0.reference.hash == String(name.dropFirst(7)) }) {
                    model.addCustom(def, at: point)
                } else if let kind = PartKind(rawValue: name), kind != .custom {
                    model.add(kind, at: point)
                }
            }
        }
        return true
    }
}
