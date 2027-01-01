import XCTest
import ECADCore
@testable import CircuitMaker

@MainActor
final class ECADPCBSessionTests: XCTestCase {
    private struct Fixture {
        var store: ECADProjectStore
        var session: ECADPCBSession
        var a: ECADComponent
        var b: ECADComponent
        var pa: PinReference
        var pb: PinReference
    }

    private func singlePin(_ name: String, width: Double = 1, height: Double = 1) -> ECADComponent {
        .init(designator: name, value: name,
              symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                         position: .init(x: 0, y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                            size: .init(width: width, height: height))]))
    }

    private func fixture(classes: [ECADNetClass] = [], bottom: Bool = false) throws -> Fixture {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B")
        d.components = [a, b]
        d.placements = [a.id: .init(position: .init(x: 10, y: 15)),
                        b.id: .init(position: .init(x: 30, y: 15), bottom: bottom)]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.board.netClasses = classes
        let store = try ECADProjectStore(document: d)
        return Fixture(store: store, session: ECADPCBSession(), a: a, b: b, pa: pa, pb: pb)
    }

    func testStartRouteAppliesNetClassDefaults() throws {
        let f = try fixture(classes: [
            .init(name: "Signal", patterns: ["SIG"], clearance: 0.7, traceWidth: 0.8,
                  minTraceWidth: 0.6, viaDiameter: 1.2, viaDrill: 0.6)
        ])
        f.session.width = 0.4; f.session.viaDiameter = 0.8; f.session.viaDrill = 0.4
        f.session.startRoute(f.pa, point: .init(x: 10, y: 15), layer: .topCopper, store: f.store)
        XCTAssertEqual(f.session.tool, .route)
        XCTAssertEqual(f.session.width, 0.8)
        XCTAssertEqual(f.session.viaDiameter, 1.2)
        XCTAssertEqual(f.session.viaDrill, 0.6)
        XCTAssertEqual(f.session.draft?.anchor, f.pa)
        XCTAssertTrue(f.session.status.contains("SIG"))
        XCTAssertTrue(f.session.status.contains("Signal"))

        // Nets without a matching class fall back to the board defaults.
        let plain = try fixture()
        plain.session.width = 0.2; plain.session.viaDiameter = 0.5; plain.session.viaDrill = 0.25
        plain.session.startRoute(plain.pa, point: .init(x: 10, y: 15), layer: .topCopper, store: plain.store)
        XCTAssertEqual(plain.session.width, 0.4)
        XCTAssertEqual(plain.session.viaDiameter, 0.8)
        XCTAssertEqual(plain.session.viaDrill, 0.4)
        XCTAssertEqual(plain.session.draft?.anchor, plain.pa)
    }

    func testChoosePourNetUsesClassClearance() throws {
        let f = try fixture(classes: [
            .init(name: "Ground", patterns: ["GND", "SIG"], clearance: 0.55, traceWidth: 0.6,
                  viaDiameter: 0.9, viaDrill: 0.45)
        ])
        f.session.choosePourNet("SIG", store: f.store)
        XCTAssertEqual(f.session.pourAnchor.map { [f.pa, f.pb].contains($0) }, true)
        XCTAssertEqual(f.session.pourClearance, 0.55)
        f.session.choosePourNet("missing", store: f.store)
        XCTAssertNil(f.session.pourAnchor)
        f.session.pourClearance = 0.3
        f.session.choosePourNet("", store: f.store)
        XCTAssertEqual(f.session.pourClearance, 0.3)
    }

    func testUnrouteRemovesCopperInOneUndoStep() throws {
        let f = try fixture()
        try f.store.update { d in
            d.traces = [.init(anchor: f.pa, layer: .topCopper, width: 0.4,
                              points: [.init(x: 10, y: 15), .init(x: 20, y: 15)], connectedPins: [f.pb]),
                        .init(anchor: f.pa, layer: .topCopper, width: 0.4,
                              points: [.init(x: 20, y: 15), .init(x: 30, y: 15)], connectedPins: [f.pb])]
            d.vias = [.init(anchor: f.pa, position: .init(x: 20, y: 15))]
        }
        XCTAssertEqual(f.session.unroute(store: f.store), 3)
        XCTAssertTrue(f.store.document.traces.isEmpty)
        XCTAssertTrue(f.store.document.vias.isEmpty)
        XCTAssertEqual(f.store.document.pours.count, 0)
        XCTAssertTrue(f.session.status.contains("Removed 2 traces and 1 vias"))

        try f.store.undo()
        XCTAssertEqual(f.store.document.traces.count, 2)
        XCTAssertEqual(f.store.document.vias.count, 1)

        // With no routed copper left there is nothing to remove and no undo step is added.
        XCTAssertEqual(f.session.unroute(store: f.store), 3)
        XCTAssertEqual(f.session.unroute(store: f.store), 0)
        XCTAssertTrue(f.session.status.contains("No routed copper"))
        try f.store.undo()
        XCTAssertEqual(f.store.document.traces.count, 2, "The empty unroute must not add an undo step")
        XCTAssertEqual(f.store.document.vias.count, 1)
    }

    func testAutorouteAppliesResultToStore() async throws {
        let f = try fixture(classes: [
            .init(name: "Signal", patterns: ["SIG"], clearance: 0.4, traceWidth: 0.5,
                  minTraceWidth: 0.4, viaDiameter: 1.0, viaDrill: 0.5)
        ])
        XCTAssertEqual(f.store.snapshot.airwires.count, 1)
        f.session.autoroute(store: f.store)
        XCTAssertTrue(f.session.autorouting)
        let deadline = Date().addingTimeInterval(15)
        while f.session.autorouting && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(f.session.autorouting)
        XCTAssertTrue(f.store.snapshot.airwires.isEmpty, f.session.status)
        XCTAssertEqual(f.store.document.traces.count, 1)
        XCTAssertEqual(f.store.document.traces.first?.width, 0.5)
        XCTAssertTrue(f.session.status.contains("Autoroute"))
        XCTAssertTrue(f.session.status.contains("1 routed"))
        XCTAssertTrue(f.session.status.contains("0 failed"))

        // The whole autoroute result is a single undo step.
        try f.store.undo()
        XCTAssertTrue(f.store.document.traces.isEmpty)
        XCTAssertEqual(f.store.snapshot.airwires.count, 1)
    }

    func testSessionPublishesCategorizedDRCIssues() async throws {
        let f = try fixture()
        try f.store.update { d in
            d.board.minAnnularRing = 0.3
            // Default via diameter 0.8 / drill 0.4 leaves a 0.20 mm ring.
            d.vias = [.init(anchor: f.pa, position: .init(x: 20, y: 15))]
        }
        f.session.changed(f.store)
        let deadline = Date().addingTimeInterval(5)
        while !f.session.issues.contains(where: { $0.kind == .annularRing }) && Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let ring = try XCTUnwrap(f.session.issues.first { $0.kind == .annularRing },
                                 "\(f.session.issues.map(\.message))")
        XCTAssertTrue(ring.message.contains("Via annular ring 0.20 mm"), ring.message)
        XCTAssertEqual(ring.severity, .error)
        XCTAssertTrue(f.session.issues.contains { $0.kind == .unrouted })
        XCTAssertTrue(ECADBoardChecks.report(f.session.issues).contains("[annularRing]"))
    }

    func testAutorouteReportsBottomLayerVia() async throws {
        let f = try fixture(bottom: true)
        f.session.autoroute(store: f.store)
        let deadline = Date().addingTimeInterval(15)
        while f.session.autorouting && Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertFalse(f.session.autorouting)
        XCTAssertTrue(f.store.snapshot.airwires.isEmpty, f.session.status)
        XCTAssertEqual(f.store.document.vias.count, 1)
        XCTAssertEqual(f.store.document.traces.count, 2)
        XCTAssertTrue(f.session.status.contains("1 routed"))
    }
}
