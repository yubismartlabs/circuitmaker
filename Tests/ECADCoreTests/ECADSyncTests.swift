import XCTest
@testable import ECADCore

final class ECADSyncTests: XCTestCase {
    private func part(_ designator: String, value: String = "1k",
                      padWidth: Double = 1, padHeight: Double = 1) -> ECADComponent {
        ECADComponent(
            designator: designator, value: value,
            symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                       position: .init(x: 0, y: 0))]),
            footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                          size: .init(width: padWidth, height: padHeight))])
        )
    }

    private func snapshot(_ document: ECADDocument) throws -> ECADSnapshot {
        try ECADResolver.resolve(document)
    }

    func testPlanIsEmptyWhenNothingChanged() throws {
        var d = ECADDocument()
        let a = part("R1"), b = part("R2")
        d.components = [a, b]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 25, y: 10))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]

        let snap = try snapshot(d)
        let baseline = ECADSyncEngine.baseline(document: snap.document, snapshot: snap)
        XCTAssertEqual(try ECADSyncEngine.baseline(document: d), baseline)
        let plan = ECADSyncEngine.plan(snapshot: snap, baseline: baseline)
        XCTAssertTrue(plan.isEmpty)
        XCTAssertFalse(plan.hasChanges)
        XCTAssertFalse(plan.hasLogicalChanges)
        XCTAssertEqual(plan.componentChangeCount, 0)
        XCTAssertEqual(plan.netChangeCount, 0)
        XCTAssertEqual(plan.totalCount, 0)
    }

    func testPlanReportsAddedRemovedAndModifiedComponentsAndNets() throws {
        var d = ECADDocument()
        let a = part("R1", value: "1k"), b = part("R2", value: "2k")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.components = [a, b]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "OLD", endpoint: .pin(pa))]
        let baseline = try ECADSyncEngine.baseline(document: d)

        // Rename and revalue R1, remove R2, and add C1 on a new net.
        var modified = a
        modified.designator = "R9"
        modified.value = "10k"
        let c = part("C1", value: "100n")
        let pc = PinReference(c.id, "1")
        d.components = [modified, c]
        d.wires = [.init(from: .pin(PinReference(modified.id, "1")), to: .pin(pc))]
        d.labels = [.init(name: "NEW", endpoint: .pin(pc))]

        let snap = try snapshot(d)
        let plan = ECADSyncEngine.plan(snapshot: snap, baseline: baseline)
        XCTAssertTrue(plan.hasLogicalChanges)
        XCTAssertTrue(plan.hasChanges)
        XCTAssertFalse(plan.isEmpty)
        XCTAssertEqual(plan.componentChangeCount, 3)
        XCTAssertEqual(plan.netChangeCount, 2)
        XCTAssertEqual(plan.totalCount, 5)

        XCTAssertEqual(plan.addedComponents.map(\.designator), ["C1"])
        XCTAssertEqual(plan.removedComponents.map(\.designator), ["R2"])
        XCTAssertEqual(plan.modifiedComponents.map(\.designator), ["R9"])
        let changed = try XCTUnwrap(plan.modifiedComponents.first)
        XCTAssertEqual(changed.id, a.id)
        XCTAssertFalse(changed.footprintChanged)
        XCTAssertTrue(changed.notes.contains("Designator R1 → R9"), "\(changed.notes)")
        XCTAssertTrue(changed.notes.contains("Value 1k → 10k"), "\(changed.notes)")

        XCTAssertEqual(plan.addedNets.map(\.name), ["NEW"])
        XCTAssertEqual(Set(try XCTUnwrap(plan.addedNets.first).addedPins), [.init(modified.id, "1"), pc])
        XCTAssertEqual(plan.removedNets.map(\.name), ["OLD"])
        XCTAssertEqual(Set(try XCTUnwrap(plan.removedNets.first).removedPins), [pa, pb])
        XCTAssertTrue(plan.changedNets.isEmpty)
        XCTAssertTrue(plan.conflicts.isEmpty, "No copper is routed, so the logical changes need no routing review")
    }

    func testPlanReportsChangedNetMembership() throws {
        var d = ECADDocument()
        let a = part("R1"), b = part("R2"), c = part("R3")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1"), pc = PinReference(c.id, "1")
        d.components = [a, b, c]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        let baseline = try ECADSyncEngine.baseline(document: d)

        // Wire the third part onto the existing net.
        d.wires.append(.init(from: .pin(pa), to: .pin(pc)))
        let snap = try snapshot(d)
        let plan = ECADSyncEngine.plan(snapshot: snap, baseline: baseline)

        XCTAssertEqual(plan.componentChangeCount, 0)
        // The named net gains a pin and the unconnected auto-net for R3 disappears.
        XCTAssertEqual(plan.changedNets.count, 1)
        let net = try XCTUnwrap(plan.changedNets.first)
        XCTAssertEqual(net.name, "SIG")
        XCTAssertEqual(net.addedPins, [pc])
        XCTAssertTrue(net.removedPins.isEmpty)
        XCTAssertTrue(plan.addedNets.isEmpty)
        XCTAssertEqual(plan.removedNets.count, 1)
        XCTAssertEqual(try XCTUnwrap(plan.removedNets.first).removedPins, [pc])
        XCTAssertEqual(plan.netChangeCount, 2)
        XCTAssertEqual(plan.totalCount, 2)
        XCTAssertTrue(plan.hasLogicalChanges)
    }

    func testApplyDetachesStaleTraceConnectionsAndPreservesPhysicalLayout() throws {
        var d = ECADDocument()
        let a = part("R1"), b = part("R2"), c = part("R3")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1"), pc = PinReference(c.id, "1")
        d.components = [a, b, c]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 25, y: 10)),
                        c.id: .init(position: .init(x: 40, y: 10))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        let trace = ECADTrace(anchor: pa, layer: .topCopper, width: 0.4,
                              points: [.init(x: 10, y: 10), .init(x: 25, y: 10)],
                              connectedPins: [pb])
        d.traces = [trace]
        let baseline = try ECADSyncEngine.baseline(document: d)

        // Rewire R1 from R2 to R3 in the schematic.
        d.wires = [.init(from: .pin(pa), to: .pin(pc))]
        d.labels = [.init(name: "NEW", endpoint: .pin(pa))]
        let snap = try snapshot(d)
        let plan = ECADSyncEngine.plan(snapshot: snap, baseline: baseline)
        XCTAssertTrue(plan.addedNets.contains { $0.name == "NEW" }, "\(plan.addedNets)")
        XCTAssertTrue(plan.removedNets.contains { $0.name == "SIG" }, "\(plan.removedNets)")
        XCTAssertTrue(plan.conflicts.contains {
            $0.kind == .staleConnection && $0.componentID == b.id && $0.netName == "NEW"
        }, "\(plan.conflicts)")
        XCTAssertTrue(plan.conflicts.contains { $0.kind == .netChange && $0.netName == "NEW" })
        XCTAssertTrue(plan.conflicts.contains { $0.kind == .netChange && $0.netName == "SIG" })

        let application = try ECADSyncEngine.apply(snapshot: snap, baseline: baseline)
        XCTAssertEqual(application.plan, plan)
        XCTAssertEqual(application.removedConnections, 1)
        let applied = application.document
        XCTAssertEqual(applied.placements, d.placements)
        XCTAssertEqual(applied.traces.count, 1)
        XCTAssertEqual(applied.traces[0].points, trace.points)
        XCTAssertEqual(applied.traces[0].layer, .topCopper)
        XCTAssertEqual(applied.traces[0].width, 0.4)
        XCTAssertEqual(applied.traces[0].anchor, pa)
        XCTAssertTrue(applied.traces[0].connectedPins.isEmpty)
        XCTAssertEqual(application.baseline, try ECADSyncEngine.baseline(document: applied))

        // A second application from the new baseline is a no-op.
        let resolved = try snapshot(applied)
        let second = try ECADSyncEngine.apply(snapshot: resolved, baseline: application.baseline)
        XCTAssertTrue(second.plan.isEmpty)
        XCTAssertEqual(second.removedConnections, 0)
        XCTAssertEqual(second.document, applied)
        XCTAssertEqual(second.baseline, application.baseline)
    }

    func testFootprintChangeConflictsOnlyWhenCopperIsRoutedToPart() throws {
        var d = ECADDocument()
        let a = part("U1"), b = part("R1"), c = part("R2")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.components = [a, b, c]
        d.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                        b.id: .init(position: .init(x: 25, y: 10)),
                        c.id: .init(position: .init(x: 40, y: 10))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.traces = [.init(anchor: pa, layer: .topCopper, width: 0.4,
                          points: [.init(x: 10, y: 10), .init(x: 25, y: 10)],
                          connectedPins: [pb])]
        let baseline = try ECADSyncEngine.baseline(document: d)

        // Change the footprint of the routed part and of an unrouted part.
        d.components[0].footprint = .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                                       size: .init(width: 2, height: 2))])
        d.components[2].footprint = .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                                       size: .init(width: 2, height: 2))])
        let snap = try snapshot(d)
        let plan = ECADSyncEngine.plan(snapshot: snap, baseline: baseline)
        XCTAssertEqual(plan.componentChangeCount, 2)
        XCTAssertEqual(Set(plan.modifiedComponents.map(\.designator)), ["U1", "R2"])
        XCTAssertTrue(plan.modifiedComponents.allSatisfy { $0.footprintChanged })
        XCTAssertTrue(plan.modifiedComponents.allSatisfy { $0.notes.contains("Footprint changed") })
        XCTAssertEqual(plan.conflicts.filter { $0.kind == .footprintChange }.map(\.componentID), [a.id])
        let conflict = try XCTUnwrap(plan.conflicts.first { $0.kind == .footprintChange })
        XCTAssertTrue(conflict.message.contains("U1"))

        let application = try ECADSyncEngine.apply(snapshot: snap, baseline: baseline)
        XCTAssertEqual(application.removedConnections, 0)
        XCTAssertEqual(application.document.placements, d.placements)
        XCTAssertEqual(application.document.traces, d.traces)
        XCTAssertTrue(application.plan.conflicts.contains {
            $0.kind == .footprintChange && $0.componentID == a.id
        })
        XCTAssertFalse(application.plan.conflicts.contains {
            $0.kind == .footprintChange && $0.componentID == c.id
        })
    }
}
