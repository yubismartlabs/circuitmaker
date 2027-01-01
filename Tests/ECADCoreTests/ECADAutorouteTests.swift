import XCTest
import ECADCore

final class ECADAutorouteTests: XCTestCase {
    private func singlePin(_ name: String, width: Double = 1, height: Double = 1) -> ECADComponent {
        .init(designator: name, value: name,
              symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                         position: .init(x: 0, y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                            size: .init(width: width, height: height))]))
    }

    func testAutorouteRoutesSimpleTwoPinNet() throws {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B")
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        let snapshot = try ECADResolver.resolve(d)
        XCTAssertEqual(snapshot.airwires.count, 1)
        let airwire = try XCTUnwrap(snapshot.airwires.first)

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 1)
        XCTAssertEqual(result.skipped, 0)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.addedTraces, 1)
        XCTAssertEqual(result.addedVias, 0)
        XCTAssertGreaterThan(result.addedLength, 19.9)
        XCTAssertEqual(snapshot.document.traces.count, 0, "Input snapshot must not be mutated")

        let trace = try XCTUnwrap(result.document.traces.first)
        XCTAssertEqual(trace.layer, .topCopper)
        XCTAssertEqual(trace.width, 0.4)
        XCTAssertEqual(trace.anchor, airwire.from)
        XCTAssertEqual(trace.connectedPins, [airwire.to])
        XCTAssertEqual(trace.points.first, airwire.start)
        XCTAssertEqual(trace.points.last, airwire.end)
        XCTAssertEqual(Set([airwire.from, airwire.to]), Set([pa, pb]))

        let resolved = try ECADResolver.resolve(result.document)
        XCTAssertTrue(resolved.airwires.isEmpty)
        XCTAssertTrue(resolved.warnings.isEmpty, "\(resolved.warnings)")
        let issues = ECADBoardChecks.check(resolved)
        XCTAssertTrue(issues.isEmpty, "\(issues.map(\.message))")
    }

    func testAutorouteAvoidsForeignCopperWithClassRules() throws {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B"), obstacle = singlePin("OBSTACLE", width: 2, height: 6)
        d.components = [a, b, obstacle]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15)),
                        obstacle.id: .init(position: .init(x: 20, y: 15))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        let po = PinReference(obstacle.id, "1")
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa)), .init(name: "BLOCK", endpoint: .pin(po))]
        d.board.netClasses = [.init(name: "Signal", patterns: ["SIG"], clearance: 0.8,
                                    traceWidth: 0.5, minTraceWidth: 0.45, viaDiameter: 1.0, viaDrill: 0.5)]
        let snapshot = try ECADResolver.resolve(d)
        XCTAssertEqual(snapshot.airwires.count, 1)

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 1)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.addedTraces, 1)
        XCTAssertEqual(result.addedVias, 0)
        let resolved = try ECADResolver.resolve(result.document)
        XCTAssertTrue(resolved.airwires.isEmpty)
        let trace = try XCTUnwrap(resolved.document.traces.first)
        XCTAssertEqual(trace.width, 0.5, "Autorouter should use the net class trace width")
        XCTAssertGreaterThan(trace.points.count, 2)
        XCTAssertTrue(trace.points.allSatisfy { ECADGeometry.inside($0, d.board.outline) })
        let issues = ECADBoardChecks.check(resolved)
        XCTAssertTrue(issues.isEmpty, "\(issues.map(\.message))")
    }

    func testAutorouteChangesLayersWithClassViaDefaults() throws {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B")
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15), bottom: true)]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.board.netClasses = [.init(name: "Signal", patterns: ["SIG"], clearance: 0.5,
                                    traceWidth: 0.5, minTraceWidth: 0.4, viaDiameter: 1.2, viaDrill: 0.6)]
        let snapshot = try ECADResolver.resolve(d)
        let airwire = try XCTUnwrap(snapshot.airwires.first)
        let fromLayer: PCBLayer = airwire.from == pa ? .topCopper : .bottomCopper
        let toLayer: PCBLayer = fromLayer == .topCopper ? .bottomCopper : .topCopper

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 1)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        XCTAssertEqual(result.addedVias, 1)
        XCTAssertEqual(result.addedTraces, 2)
        let via = try XCTUnwrap(result.document.vias.first)
        XCTAssertEqual(via.diameter, 1.2)
        XCTAssertEqual(via.drill, 0.6)
        XCTAssertTrue(result.document.traces.contains { $0.layer == fromLayer && $0.width == 0.5 && $0.connectedPins.isEmpty })
        XCTAssertTrue(result.document.traces.contains {
            $0.layer == toLayer && $0.width == 0.5 && $0.connectedPins == [airwire.to]
        })

        let resolved = try ECADResolver.resolve(result.document)
        XCTAssertTrue(resolved.airwires.isEmpty)
        XCTAssertTrue(resolved.warnings.isEmpty, "\(resolved.warnings)")
        let issues = ECADBoardChecks.check(resolved)
        XCTAssertTrue(issues.isEmpty, "\(issues.map(\.message))")
    }

    func testAutorouteReportsBlockedTarget() throws {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B"), blocker = singlePin("BLOCKER", width: 10, height: 10)
        d.components = [a, b, blocker]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15)),
                        blocker.id: .init(position: .init(x: 30, y: 15))]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        let pblock = PinReference(blocker.id, "1")
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa)), .init(name: "BLOCK", endpoint: .pin(pblock))]
        let snapshot = try ECADResolver.resolve(d)
        let airwire = try XCTUnwrap(snapshot.airwires.first)

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 0)
        XCTAssertEqual(result.addedTraces, 0)
        XCTAssertEqual(result.addedVias, 0)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(result.failures.first?.net, "SIG")
        XCTAssertEqual(result.failures.first?.from, airwire.from)
        XCTAssertEqual(result.failures.first?.to, airwire.to)
        XCTAssertTrue(result.failures.first?.reason.contains("pad") == true)
        XCTAssertEqual(result.document, snapshot.document)
    }

    func testAutorouteRoutesCrossingNetsWithoutClearanceViolations() throws {
        var d = ECADDocument()
        let a1 = singlePin("A1"), a2 = singlePin("A2"), b1 = singlePin("B1"), b2 = singlePin("B2")
        d.components = [a1, a2, b1, b2]
        d.placements = [a1.id: .init(position: .init(x: 10, y: 15)),
                        a2.id: .init(position: .init(x: 35, y: 15)),
                        b1.id: .init(position: .init(x: 22.5, y: 5)),
                        b2.id: .init(position: .init(x: 22.5, y: 30))]
        let pa1 = PinReference(a1.id, "1"), pa2 = PinReference(a2.id, "1")
        let pb1 = PinReference(b1.id, "1"), pb2 = PinReference(b2.id, "1")
        d.labels = [.init(name: "SIG_A", endpoint: .pin(pa1)), .init(name: "SIG_B", endpoint: .pin(pb1))]
        d.wires = [.init(from: .pin(pa1), to: .pin(pa2)), .init(from: .pin(pb1), to: .pin(pb2))]
        let snapshot = try ECADResolver.resolve(d)
        XCTAssertEqual(snapshot.airwires.count, 2)

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 0.5))
        XCTAssertEqual(result.routed, 2)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        let resolved = try ECADResolver.resolve(result.document)
        XCTAssertTrue(resolved.airwires.isEmpty)
        XCTAssertTrue(resolved.warnings.isEmpty, "\(resolved.warnings)")
        let issues = ECADBoardChecks.check(resolved)
        XCTAssertTrue(issues.isEmpty, "\(issues.map(\.message))")
    }

    func testAutorouteNetFilterLeavesOtherNetsUnrouted() throws {
        var d = ECADDocument()
        let a1 = singlePin("A1"), a2 = singlePin("A2"), b1 = singlePin("B1"), b2 = singlePin("B2")
        d.components = [a1, a2, b1, b2]
        d.placements = [a1.id: .init(position: .init(x: 10, y: 12)),
                        a2.id: .init(position: .init(x: 25, y: 12)),
                        b1.id: .init(position: .init(x: 10, y: 40)),
                        b2.id: .init(position: .init(x: 25, y: 40))]
        let p1 = PinReference(a1.id, "1"), p2 = PinReference(a2.id, "1")
        let p3 = PinReference(b1.id, "1"), p4 = PinReference(b2.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(p1)), .init(name: "AUX", endpoint: .pin(p3))]
        d.wires = [.init(from: .pin(p1), to: .pin(p2)), .init(from: .pin(p3), to: .pin(p4))]
        let snapshot = try ECADResolver.resolve(d)
        XCTAssertEqual(snapshot.airwires.count, 2)

        let result = ECADAutorouter.route(snapshot, options: .init(cellSize: 1, nets: ["SIG"]))
        XCTAssertEqual(result.routed, 1)
        XCTAssertTrue(result.failures.isEmpty, "\(result.failures)")
        let resolved = try ECADResolver.resolve(result.document)
        XCTAssertEqual(resolved.airwires.count, 1)
        let remaining = resolved.nets.values.first { $0.pins.contains(resolved.airwires[0].from) }
        XCTAssertEqual(remaining?.name, "AUX")
        XCTAssertTrue(ECADBoardChecks.check(resolved).allSatisfy { $0.id.hasPrefix("unrouted:") })
    }
}
