import XCTest
import ECADCore
@testable import CircuitMaker

final class WireRoutingTests: XCTestCase {
    private struct Rect {
        let minX: Double, maxX: Double, minY: Double, maxY: Double
        init(_ points: [ECADPoint]) {
            minX = points.map(\.x).min()!
            maxX = points.map(\.x).max()!
            minY = points.map(\.y).min()!
            maxY = points.map(\.y).max()!
        }
    }
    private struct PinGeometry {
        let reference: PinReference
        let outer: ECADPoint
        let inner: ECADPoint
    }
    private let eps = 1e-6

    private func pinGeometry(_ component: ECADComponent) -> [PinGeometry] {
        component.symbol.pins.map { pin in
            let angle = pin.angle * .pi / 180
            let inner = component.schematicWorld(.init(x: pin.position.x + cos(angle) * pin.length,
                                                        y: pin.position.y - sin(angle) * pin.length))
            return PinGeometry(reference: PinReference(component.id, pin.pinNumber),
                               outer: component.schematicWorld(pin.position), inner: inner)
        }
    }

    private func bodyRect(_ component: ECADComponent) -> Rect? {
        var points: [ECADPoint] = []
        for graphic in component.symbol.graphics {
            switch graphic {
            case let .line(a, b):
                points += [component.schematicWorld(a), component.schematicWorld(b)]
            case let .rectangle(a, b), let .ellipse(a, b):
                points += [a, b, .init(x: b.x, y: a.y), .init(x: a.x, y: b.y)].map(component.schematicWorld)
            case let .polyline(p):
                points += p.map(component.schematicWorld)
            case let .arc(a, b, c):
                points += [a, b, c].map(component.schematicWorld)
            case .text:
                break
            }
        }
        return points.isEmpty ? nil : Rect(points)
    }

    private func crossesInterior(_ a: ECADPoint, _ b: ECADPoint, _ r: Rect) -> Bool {
        if abs(a.y - b.y) <= eps {
            guard a.y > r.minY + eps && a.y < r.maxY - eps else { return false }
            let lo = max(min(a.x, b.x), r.minX), hi = min(max(a.x, b.x), r.maxX)
            return hi - lo > eps
        }
        if abs(a.x - b.x) <= eps {
            guard a.x > r.minX + eps && a.x < r.maxX - eps else { return false }
            let lo = max(min(a.y, b.y), r.minY), hi = min(max(a.y, b.y), r.maxY)
            return hi - lo > eps
        }
        return false
    }

    /// Length of the collinear overlap between two orthogonal segments.
    private func overlapLength(_ a: ECADPoint, _ b: ECADPoint,
                               _ c: ECADPoint, _ d: ECADPoint) -> Double {
        if abs(a.y - b.y) <= eps && abs(c.y - d.y) <= eps && abs(a.y - c.y) <= eps {
            return max(0, min(max(a.x, b.x), max(c.x, d.x)) - max(min(a.x, b.x), min(c.x, d.x)))
        }
        if abs(a.x - b.x) <= eps && abs(c.x - d.x) <= eps && abs(a.x - c.x) <= eps {
            return max(0, min(max(a.y, b.y), max(c.y, d.y)) - max(min(a.y, b.y), min(c.y, d.y)))
        }
        return 0
    }

    /// A route may touch a pin only at that terminal pin's outer endpoint, and may never
    /// run along the pin or cut across it (including other components' pins).
    private func pinContactIsInvalid(segment a: ECADPoint, _ b: ECADPoint,
                                     pin: PinGeometry, allowedPoint: ECADPoint?) -> Bool {
        let r = (x: b.x - a.x, y: b.y - a.y)
        let s = (x: pin.inner.x - pin.outer.x, y: pin.inner.y - pin.outer.y)
        let denominator = r.x * s.y - r.y * s.x
        let offset = (x: pin.outer.x - a.x, y: pin.outer.y - a.y)
        if abs(denominator) <= eps {
            // Parallel: check for collinearity.
            guard abs(offset.x * r.y - offset.y * r.x) <= 1e-5 else { return false }
            let overlap = overlapLength(a, b, pin.outer, pin.inner)
            if overlap > 1e-5 { return true }
            // Touching at a single point is only acceptable at an allowed terminal endpoint.
            guard let allowed = allowedPoint else {
                return ECADGeometry.segment(a, b, pin.outer, pin.inner) < 1e-5
            }
            let sharedAllowed = ECADGeometry.pointSegment(allowed, a, b) < 1e-5 &&
                ECADGeometry.pointSegment(allowed, pin.outer, pin.inner) < 1e-5
            return !sharedAllowed && ECADGeometry.segment(a, b, pin.outer, pin.inner) < 1e-5
        }
        let t = (offset.x * s.y - offset.y * s.x) / denominator
        let u = (offset.x * r.y - offset.y * r.x) / denominator
        guard t >= -eps, t <= 1 + eps, u >= -eps, u <= 1 + eps else { return false }
        let hit = ECADPoint(x: a.x + t * r.x, y: a.y + t * r.y)
        guard let allowed = allowedPoint else { return true }
        return ECADCanvasGeometry.distance(hit, allowed) > 1e-5
    }

    private func assertRoutesAreClean(_ doc: ECADDocument, label: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let prefix = label.isEmpty ? "" : "[\(label)] "
        let routes = ECADCanvasGeometry.routedPaths(in: doc)
        let bodies = doc.components.compactMap { component -> (String, Rect)? in
            guard let rect = bodyRect(component) else { return nil }
            return (component.designator, rect)
        }
        let pins = doc.components.flatMap(pinGeometry)
        for wire in doc.wires {
            guard let route = routes[wire.id], route.count >= 2,
                  let start = ECADCanvasGeometry.point(wire.from, in: doc),
                  let end = ECADCanvasGeometry.point(wire.to, in: doc) else {
                XCTFail("\(prefix)Missing route for wire \(wire.id)", file: file, line: line)
                continue
            }
            XCTAssertEqual(route.first!.x, start.x, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(route.first!.y, start.y, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(route.last!.x, end.x, accuracy: 1e-6, file: file, line: line)
            XCTAssertEqual(route.last!.y, end.y, accuracy: 1e-6, file: file, line: line)
            let terminalPins: Set<PinReference> = Set([wire.from, wire.to].compactMap { end -> PinReference? in
                if case let .pin(pin) = end { return pin }
                return nil
            })
            for index in 0..<(route.count - 1) {
                let a = route[index], b = route[index + 1]
                XCTAssertTrue(a != b, "Zero-length route segment", file: file, line: line)
                XCTAssertTrue(abs(a.x - b.x) <= eps || abs(a.y - b.y) <= eps,
                              "\(prefix)Non-orthogonal segment \(a) -> \(b)", file: file, line: line)
                for (designator, body) in bodies {
                    XCTAssertFalse(crossesInterior(a, b, body),
                                   "\(prefix)Wire \(wire.id) crosses body of \(designator): \(a) -> \(b)",
                                   file: file, line: line)
                }
                for pin in pins {
                    let allowed = terminalPins.contains(pin.reference) ? pin.outer : nil
                    XCTAssertFalse(pinContactIsInvalid(segment: a, b, pin: pin, allowedPoint: allowed),
                                   "\(prefix)Wire \(wire.id) touches pin \(pin.reference): \(a) -> \(b)",
                                   file: file, line: line)
                }
            }
        }
        // Different wires may only share the short departure stub at a common pin.
        for i in 0..<doc.wires.count {
            guard let first = routes[doc.wires[i].id] else { continue }
            for j in (i + 1)..<doc.wires.count {
                guard let second = routes[doc.wires[j].id] else { continue }
                let sharedTerminal = doc.wires[i].from == doc.wires[j].from ||
                    doc.wires[i].from == doc.wires[j].to ||
                    doc.wires[i].to == doc.wires[j].from ||
                    doc.wires[i].to == doc.wires[j].to
                for a in 0..<(first.count - 1) {
                    for b in 0..<(second.count - 1) {
                        let overlap = overlapLength(first[a], first[a + 1], second[b], second[b + 1])
                        guard overlap > 1e-5 else { continue }
                        XCTAssertTrue(sharedTerminal,
                                      "\(prefix)Wires \(doc.wires[i].id) and \(doc.wires[j].id) overlap without a shared endpoint",
                                      file: file, line: line)
                        if sharedTerminal {
                            XCTAssertLessThan(overlap, 1.5,
                                              "\(prefix)Wires overlap beyond the terminal stub",
                                              file: file, line: line)
                        }
                    }
                }
            }
        }
    }

    func testBlinkAutomaticRoutesAvoidSymbolsAndPins() throws {
        let doc = try ECADCatalog.importCircuit(.example())
        assertRoutesAreClean(doc)
        // The GND wire must detour around the LED rather than running through it.
        let led = try XCTUnwrap(doc.components.first { $0.designator == "D1" })
        let ledBody = try XCTUnwrap(bodyRect(led))
        let ledPin2 = ECADCanvasGeometry.point(.pin(PinReference(led.id, "2")), in: doc)!
        let gndWire = try XCTUnwrap(doc.wires.first { wire in
            let ends = [wire.from, wire.to]
            let touchesLed2 = ends.contains(.pin(PinReference(led.id, "2")))
            let touchesUno = ends.contains { end in
                if case let .pin(pin) = end { return pin.componentID != led.id }
                return false
            }
            return touchesLed2 && touchesUno
        })
        let route = try XCTUnwrap(ECADCanvasGeometry.routedPaths(in: doc)[gndWire.id])
        XCTAssertTrue(route.first == ledPin2 || route.last == ledPin2)
        XCTAssertGreaterThan(route.count, 2)
        XCTAssertTrue(route.contains { $0.y > ledBody.maxY + 0.5 },
                      "GND wire should clear the LED body")
    }

    func testAllExampleCircuitsRouteCleanly() throws {
        for example in Example.allCases {
            let doc = try ECADCatalog.importCircuit(example.circuit)
            assertRoutesAreClean(doc, label: example.rawValue)
        }
    }

    func testWireDetoursAroundBlockingSymbol() throws {
        func singlePin(_ designator: String, at point: ECADPoint) -> ECADComponent {
            ECADComponent(designator: designator, value: designator,
                          symbol: .init(pins: [.init(pinNumber: "1", pinName: "1", electricalType: .passive,
                                                     position: .init(x: 0, y: 0))]),
                          schematicPosition: point)
        }
        let left = singlePin("U1", at: .init(x: 0, y: 0))
        let right = singlePin("U2", at: .init(x: 30, y: 0))
        let blockerBody = Rect([.init(x: 13, y: -3), .init(x: 17, y: 3)])
        let blocker = ECADComponent(designator: "U3", value: "Block",
                                    symbol: .init(pins: [], graphics: [
                                        .rectangle(.init(x: -2, y: -3), .init(x: 2, y: 3))
                                    ]),
                                    schematicPosition: .init(x: 15, y: 0))
        var doc = ECADDocument()
        doc.components = [left, right, blocker]
        doc.wires = [.init(from: .pin(PinReference(left.id, "1")), to: .pin(PinReference(right.id, "1")))]
        let route = ECADCanvasGeometry.path(doc.wires[0], in: doc)
        XCTAssertGreaterThan(route.count, 2)
        XCTAssertEqual(route.first, .init(x: 0, y: 0))
        XCTAssertEqual(route.last, .init(x: 30, y: 0))
        XCTAssertTrue(route.contains { abs($0.y) >= 4 - 1e-6 },
                      "Route should go around the keep-out rectangle: \(route)")
        for index in 0..<(route.count - 1) {
            let a = route[index], b = route[index + 1]
            XCTAssertTrue(abs(a.x - b.x) <= eps || abs(a.y - b.y) <= eps)
            XCTAssertFalse(crossesInterior(a, b, blockerBody))
        }
    }

    func testExplicitWaypointsArePreservedAndUnmodified() throws {
        func singlePin(_ designator: String, at point: ECADPoint) -> ECADComponent {
            ECADComponent(designator: designator, value: designator,
                          symbol: .init(pins: [.init(pinNumber: "1", pinName: "1", electricalType: .passive,
                                                     position: .init(x: 0, y: 0))]),
                          schematicPosition: point)
        }
        let a = singlePin("U1", at: .init(x: 0, y: 0))
        let b = singlePin("U2", at: .init(x: 20, y: 0))
        let waypoints = [ECADPoint(x: 0, y: 10), ECADPoint(x: 20, y: 10)]
        var doc = ECADDocument()
        doc.components = [a, b]
        doc.wires = [.init(from: .pin(PinReference(a.id, "1")), to: .pin(PinReference(b.id, "1")),
                           points: waypoints)]
        let route = ECADCanvasGeometry.path(doc.wires[0], in: doc)
        XCTAssertEqual(route, [.init(x: 0, y: 0), waypoints[0], waypoints[1], .init(x: 20, y: 0)])
        XCTAssertEqual(doc.wires[0].points, waypoints)
    }

    func testRoutesStayOrthogonalAndClearBodiesAfterRotation() throws {
        var doc = try ECADCatalog.importCircuit(.example())
        let ledIndex = try XCTUnwrap(doc.components.firstIndex { $0.designator == "D1" })
        for rotation in [90.0, 180.0, 270.0, 0.0] {
            doc.components[ledIndex].schematicRotation = rotation
            assertRoutesAreClean(doc)
        }
    }
}
