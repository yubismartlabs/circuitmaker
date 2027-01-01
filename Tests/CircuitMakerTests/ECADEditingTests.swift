import XCTest
import ECADCore
@testable import CircuitMaker

// MARK: - Schematic bulk actions

@MainActor
final class ECADActionsTests: XCTestCase {
    private func singlePinSymbol() -> SchematicSymbol {
        .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                            position: .init(x: 0, y: 0))])
    }

    private func smdFootprint() -> ECADCore.PCBFootprint {
        .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                             size: .init(width: 1, height: 1))])
    }

    private func part(_ designator: String, x: Double = 0, y: Double = 0,
                      sheet: UUID = ECADSheet.rootID) -> ECADComponent {
        ECADComponent(designator: designator, value: designator,
                      symbol: singlePinSymbol(), footprint: smdFootprint(),
                      sheetID: sheet, schematicPosition: .init(x: x, y: y))
    }

    private func store(_ components: [ECADComponent]) throws -> ECADProjectStore {
        var document = ECADDocument()
        document.components = components
        return try ECADProjectStore(document: document)
    }

    func testRotateMultipleComponentsIsSingleUndoStep() throws {
        let a = part("R1", x: 10, y: 10), b = part("R2", x: 30, y: 10)
        let store = try store([a, b])
        XCTAssertFalse(store.canUndo)

        try ECADActions.rotate([a.id, b.id], store: store)
        XCTAssertEqual(store.components.first { $0.id == a.id }?.schematicRotation, 90)
        XCTAssertEqual(store.components.first { $0.id == b.id }?.schematicRotation, 90)
        XCTAssertTrue(store.canUndo)

        try store.undo()
        XCTAssertEqual(store.components.first { $0.id == a.id }?.schematicRotation, 0)
        XCTAssertEqual(store.components.first { $0.id == b.id }?.schematicRotation, 0)
        XCTAssertFalse(store.canUndo, "Both rotations must belong to one undo step")

        // Empty and unknown-id selections add no undo step.
        let document = store.document
        try ECADActions.rotate([], store: store)
        try ECADActions.rotate([UUID()], store: store)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.document, document)
    }

    func testSingleRotationRepairsWireRoutesAndWrapsAt360() throws {
        let a = part("R1", x: 10, y: 10), b = part("R2", x: 30, y: 10)
        var document = ECADDocument()
        document.components = [a, b]
        document.wires = [.init(from: .pin(PinReference(a.id, "1")), to: .pin(PinReference(b.id, "1")))]
        let store = try ECADProjectStore(document: document)

        // The shorthand overload rotates one component; four quarter turns wrap to zero.
        for expected in [90.0, 180.0, 270.0, 0.0] {
            try ECADActions.rotate(a.id, store: store)
            XCTAssertEqual(store.components.first { $0.id == a.id }?.schematicRotation, expected)
            XCTAssertEqual(store.components.first { $0.id == b.id }?.schematicRotation, 0)
        }
        // Every wire endpoint must still project to a pin after each rotation.
        let wire = try XCTUnwrap(store.wires.first)
        let path = ECADCanvasGeometry.path(wire, in: store.document)
        XCTAssertGreaterThanOrEqual(path.count, 2)
        XCTAssertEqual(ECADCanvasGeometry.project(.init(x: 10, y: 10), path[0], path[1]),
                       ECADPoint(x: 10, y: 10))
        for index in 0..<(path.count - 1) {
            XCTAssertTrue(path[index].x == path[index + 1].x || path[index].y == path[index + 1].y)
        }
        XCTAssertTrue(store.canUndo)
    }

    func testRotationKeepsAutomaticWireWaypointFree() throws {
        let a = part("R1", x: 10, y: 10), b = part("R2", x: 30, y: 10)
        var document = ECADDocument()
        document.components = [a, b]
        document.wires = [.init(from: .pin(PinReference(a.id, "1")), to: .pin(PinReference(b.id, "1")))]
        let store = try ECADProjectStore(document: document)

        try ECADActions.rotate(a.id, store: store)
        XCTAssertEqual(store.components.first { $0.id == a.id }?.schematicRotation, 90)
        let wire = try XCTUnwrap(store.wires.first)
        XCTAssertTrue(wire.points.isEmpty, "Automatic wires should stay automatic after rotation")
        let path = ECADCanvasGeometry.path(wire, in: store.document)
        XCTAssertGreaterThanOrEqual(path.count, 2)
        for index in 0..<(path.count - 1) {
            XCTAssertTrue(path[index].x == path[index + 1].x || path[index].y == path[index + 1].y)
        }
    }

    func testDuplicateMultipleAllocatesUniqueDesignatorsOffsetsAndIsOneUndoStep() throws {
        let a = part("R1", x: 10, y: 20), b = part("R2", x: 40, y: 20)
        let store = try store([a, b])

        let created = try ECADActions.duplicate([a.id, b.id], store: store)
        XCTAssertEqual(created.count, 2)
        XCTAssertEqual(store.components.count, 4)
        XCTAssertEqual(Set(created).count, 2)
        XCTAssertTrue(Set(created).isDisjoint(with: [a.id, b.id]))

        let copies = created.compactMap { id in store.components.first { $0.id == id } }
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(Set(copies.map(\.designator)), ["R3", "R4"])

        // Copies keep the source order and are offset by +5.08 mm on both axes.
        XCTAssertEqual(copies[0].schematicPosition.x - a.schematicPosition.x, 5.08, accuracy: 1e-9)
        XCTAssertEqual(copies[0].schematicPosition.y - a.schematicPosition.y, 5.08, accuracy: 1e-9)
        XCTAssertEqual(copies[1].schematicPosition.x - b.schematicPosition.x, 5.08, accuracy: 1e-9)
        XCTAssertEqual(copies[1].schematicPosition.y - b.schematicPosition.y, 5.08, accuracy: 1e-9)
        XCTAssertEqual(copies[0].symbol, a.symbol)
        XCTAssertEqual(copies[0].footprint, a.footprint)
        XCTAssertEqual(copies[0].sheetID, a.sheetID)

        // Originals are untouched.
        XCTAssertEqual(store.components.first { $0.id == a.id }?.designator, "R1")
        XCTAssertEqual(store.components.first { $0.id == a.id }?.schematicPosition, ECADPoint(x: 10, y: 20))
        XCTAssertEqual(store.components.first { $0.id == b.id }?.designator, "R2")

        // A single undo removes both copies.
        try store.undo()
        XCTAssertEqual(store.components.count, 2)
        XCTAssertEqual(store.components.map(\.id), [a.id, b.id])
        XCTAssertFalse(store.canUndo)

        // Unknown ids are ignored without creating an undo step.
        let none = try ECADActions.duplicate([UUID()], store: store)
        XCTAssertTrue(none.isEmpty)
        XCTAssertEqual(store.components.count, 2)
        XCTAssertFalse(store.canUndo)

        // A second duplicate round picks the next free designators.
        let firstCopy = try XCTUnwrap(try ECADActions.duplicate(a.id, store: store))
        let secondCopy = try XCTUnwrap(try ECADActions.duplicate(a.id, store: store))
        XCTAssertEqual(Set([firstCopy, secondCopy].compactMap { id in store.components.first { $0.id == id }?.designator }),
                       ["R3", "R4"])
    }

    func testDeleteMultipleComponentsCleansCopperAndIsSingleUndoStep() throws {
        let a = part("U1"), b = part("R1"), c = part("R2")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1"), pc = PinReference(c.id, "1")
        var document = ECADDocument()
        document.components = [a, b, c]
        document.placements = [a.id: .init(position: .init(x: 10, y: 10)),
                               b.id: .init(position: .init(x: 30, y: 10)),
                               c.id: .init(position: .init(x: 50, y: 10))]
        document.wires = [.init(from: .pin(pa), to: .pin(pb)),
                          .init(from: .pin(pb), to: .pin(pc))]
        document.labels = [.init(name: "SIG", endpoint: .pin(pa)),
                           .init(name: "OTHER", endpoint: .pin(pc))]
        document.traces = [.init(anchor: pa, layer: .topCopper, width: 0.4,
                                 points: [.init(x: 10, y: 10), .init(x: 20, y: 10)],
                                 connectedPins: [pb])]
        document.vias = [.init(anchor: pa, position: .init(x: 20, y: 10))]
        document.pours = [.init(anchor: pb, layer: .topCopper,
                                boundary: [.init(x: 0, y: 0), .init(x: 10, y: 0),
                                           .init(x: 10, y: 10), .init(x: 0, y: 10)])]
        let store = try ECADProjectStore(document: document)

        try ECADActions.delete([.component(a.id), .component(b.id)], store: store)
        XCTAssertEqual(store.components.map(\.id), [c.id])
        XCTAssertTrue(store.wires.isEmpty, "Wires connected to deleted components are removed")
        XCTAssertEqual(store.document.labels.map(\.name), ["OTHER"])
        XCTAssertNil(store.document.placements[a.id])
        XCTAssertNil(store.document.placements[b.id])
        XCTAssertEqual(Set(store.document.placements.keys), [c.id])
        XCTAssertTrue(store.document.traces.isEmpty)
        XCTAssertTrue(store.document.vias.isEmpty)
        XCTAssertTrue(store.document.pours.isEmpty)

        try store.undo()
        XCTAssertEqual(store.components.count, 3)
        XCTAssertEqual(store.wires.count, 2)
        XCTAssertEqual(store.document.labels.count, 2)
        XCTAssertEqual(store.document.placements.count, 3)
        XCTAssertEqual(store.document.traces.count, 1)
        XCTAssertEqual(store.document.vias.count, 1)
        XCTAssertEqual(store.document.pours.count, 1)
        XCTAssertFalse(store.canUndo, "The whole batch delete must belong to one undo step")
    }

    func testDeleteWireLeavesComponentsAndOtherWires() throws {
        let a = part("R1"), b = part("R2"), c = part("R3")
        let w1 = ECADWire(from: .pin(PinReference(a.id, "1")), to: .pin(PinReference(b.id, "1")))
        let w2 = ECADWire(from: .pin(PinReference(b.id, "1")), to: .pin(PinReference(c.id, "1")))
        var document = ECADDocument()
        document.components = [a, b, c]
        document.wires = [w1, w2]
        let store = try ECADProjectStore(document: document)

        try ECADActions.delete([.wire(w1.id)], store: store)
        XCTAssertEqual(store.components.count, 3)
        XCTAssertEqual(store.wires.map(\.id), [w2.id])

        try store.undo()
        XCTAssertEqual(store.wires.count, 2)
        XCTAssertFalse(store.canUndo)

        // Deleting nothing is a no-op and must not push an undo step.
        let before = store.document
        try ECADActions.delete([], store: store)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.document, before)
    }

    func testRemoveSheetDeletesDescendantsAndCopperButNotRoot() throws {
        let root = ECADSheet.rootID
        let child = ECADSheet(name: "Power")
        let grandchild = ECADSheet(name: "Sub", parentID: child.id)
        let r1 = part("R1", sheet: root), r2 = part("R2", sheet: root)
        let c1 = part("R3", sheet: child.id), c2 = part("R4", sheet: child.id)
        let g1 = part("R5", sheet: grandchild.id), g2 = part("R6", sheet: grandchild.id)
        let p1 = PinReference(r1.id, "1"), p2 = PinReference(r2.id, "1")
        let c1p = PinReference(c1.id, "1"), c2p = PinReference(c2.id, "1")
        let g1p = PinReference(g1.id, "1"), g2p = PinReference(g2.id, "1")

        var document = ECADDocument()
        document.sheets += [child, grandchild]
        document.components = [r1, r2, c1, c2, g1, g2]
        document.placements = [r1.id: .init(position: .init(x: 10, y: 10)),
                               c1.id: .init(position: .init(x: 30, y: 10))]
        // Wires must join endpoints on the same sheet.
        document.wires = [.init(from: .pin(p1), to: .pin(p2)),
                          .init(from: .pin(c1p), to: .pin(c2p)),
                          .init(from: .pin(g1p), to: .pin(g2p))]
        let store = try ECADProjectStore(document: document)

        try ECADActions.removeSheet(child.id, store: store)
        XCTAssertEqual(store.document.sheets.map(\.id), [root])
        XCTAssertEqual(store.components.map(\.id), [r1.id, r2.id])
        XCTAssertEqual(store.wires.count, 1)
        XCTAssertEqual(Set(store.document.placements.keys), [r1.id])
        XCTAssertTrue(store.canUndo)

        try store.undo()
        XCTAssertEqual(store.document.sheets.count, 3)
        XCTAssertEqual(store.components.count, 6)
        XCTAssertEqual(store.wires.count, 3)
        XCTAssertEqual(store.document.placements.count, 2)
        XCTAssertFalse(store.canUndo)

        // The root sheet is protected: removing it is a no-op.
        let before = store.document
        try ECADActions.removeSheet(root, store: store)
        XCTAssertFalse(store.canUndo)
        XCTAssertEqual(store.document, before)
    }
}

// MARK: - PCB multi-selection and bulk edits

@MainActor
final class ECADPCBEditingTests: XCTestCase {
    private struct Fixture {
        var store: ECADProjectStore
        var session: ECADPCBSession
        var a: ECADComponent
        var b: ECADComponent
        var pa: PinReference
        var pb: PinReference
        var traceID: UUID
    }

    private func singlePin(_ name: String) -> ECADComponent {
        .init(designator: name, value: name,
              symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                         position: .init(x: 0, y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                            size: .init(width: 1, height: 1))]))
    }

    private func makeFixture() throws -> Fixture {
        var d = ECADDocument()
        let a = singlePin("A"), b = singlePin("B")
        d.components = [a, b]
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1")
        d.placements = [a.id: .init(position: .init(x: 10, y: 25)),
                        b.id: .init(position: .init(x: 30, y: 25))]
        d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
        d.wires = [.init(from: .pin(pa), to: .pin(pb))]
        let trace = ECADTrace(anchor: pa, layer: .topCopper, width: 0.4,
                              points: [.init(x: 10, y: 25), .init(x: 20, y: 25), .init(x: 30, y: 25)],
                              connectedPins: [pb])
        d.traces = [trace]
        let store = try ECADProjectStore(document: d)
        return Fixture(store: store, session: ECADPCBSession(), a: a, b: b,
                       pa: pa, pb: pb, traceID: trace.id)
    }

    func testSelectionHelpersAndPruning() throws {
        let f = try makeFixture()
        let traceSel = ECADPCBSelection.trace(f.traceID)

        f.session.select(.component(f.a.id), store: f.store)
        XCTAssertEqual(f.session.selection, .component(f.a.id))
        XCTAssertEqual(f.session.multiSelection, [.component(f.a.id)])
        XCTAssertEqual(f.session.effectiveSelection, [.component(f.a.id)])
        XCTAssertEqual(f.session.selectedComponents, [f.a.id])

        f.session.setSelection([.component(f.a.id), traceSel, .pin(f.pa)], primary: traceSel, store: f.store)
        XCTAssertEqual(f.session.selection, traceSel)
        XCTAssertEqual(f.session.multiSelection, [.component(f.a.id), traceSel, .pin(f.pa)])
        XCTAssertEqual(f.session.effectiveSelection, f.session.multiSelection)
        XCTAssertEqual(Set(f.session.selectedComponents), [f.a.id])

        // Without an explicit primary the current primary survives when still selected.
        f.session.setSelection([.component(f.a.id), traceSel], primary: nil, store: f.store)
        XCTAssertEqual(f.session.selection, traceSel)

        // A primary outside the new set falls back to a member of that set.
        f.session.setSelection([.component(f.a.id)], primary: .via(UUID()), store: f.store)
        XCTAssertEqual(f.session.selection, .component(f.a.id))
        XCTAssertEqual(f.session.multiSelection, [.component(f.a.id)])

        // Toggling adds the item as primary.
        f.session.toggleSelection(traceSel, store: f.store)
        XCTAssertEqual(f.session.selection, traceSel)
        XCTAssertEqual(f.session.multiSelection, [.component(f.a.id), traceSel])

        // Toggling off a non-primary keeps the primary.
        f.session.toggleSelection(.component(f.a.id), store: f.store)
        XCTAssertEqual(f.session.multiSelection, [traceSel])
        XCTAssertEqual(f.session.selection, traceSel)

        // Toggling off the primary promotes a remaining item.
        f.session.toggleSelection(.pin(f.pa), store: f.store)
        XCTAssertEqual(f.session.selection, .pin(f.pa))
        f.session.toggleSelection(traceSel, store: f.store)
        XCTAssertEqual(f.session.multiSelection, [.pin(f.pa)])
        XCTAssertEqual(f.session.selection, .pin(f.pa))

        // Toggling off the last item clears everything.
        f.session.toggleSelection(.pin(f.pa), store: f.store)
        XCTAssertTrue(f.session.multiSelection.isEmpty)
        XCTAssertNil(f.session.selection)
        XCTAssertTrue(f.session.effectiveSelection.isEmpty)

        // effectiveSelection falls back to the primary if multiSelection is empty.
        f.session.selection = .component(f.a.id)
        XCTAssertEqual(f.session.effectiveSelection, [.component(f.a.id)])
        f.session.select(nil, store: f.store)

        // Selections referencing removed objects are pruned after undo/delete.
        f.session.setSelection([.component(f.a.id), traceSel], primary: traceSel, store: f.store)
        try f.store.update { $0.traces = [] }
        f.session.pruneSelection(f.store)
        XCTAssertEqual(f.session.multiSelection, [.component(f.a.id)])
        XCTAssertEqual(f.session.selection, .component(f.a.id))

        f.session.select(traceSel, store: f.store)
        f.session.pruneSelection(f.store)
        XCTAssertTrue(f.session.multiSelection.isEmpty)
        XCTAssertNil(f.session.selection)
    }

    func testMoveManyUpdatesAllPlacementsInOneUndoStepAndDetachesTraces() throws {
        let f = try makeFixture()
        let originalA = PCBPlacement(position: .init(x: 10, y: 25))
        let originalB = PCBPlacement(position: .init(x: 30, y: 25))
        let newA = PCBPlacement(position: .init(x: 15, y: 25), rotation: 90)
        let newB = PCBPlacement(position: .init(x: 40, y: 30), bottom: true)
        XCTAssertEqual(f.store.document.placements[f.a.id], originalA)
        XCTAssertEqual(f.store.document.placements[f.b.id], originalB)
        XCTAssertEqual(f.store.document.traces.first?.connectedPins, [f.pb])
        XCTAssertFalse(f.store.canUndo)

        f.session.moveMany([f.a.id: newA, f.b.id: newB], store: f.store)
        XCTAssertEqual(f.store.document.placements[f.a.id], newA)
        XCTAssertEqual(f.store.document.placements[f.b.id], newB)
        XCTAssertEqual(f.store.document.traces.count, 1)
        XCTAssertTrue(f.store.document.traces.first?.connectedPins.isEmpty ?? false,
                      "Moving an endpoint must detach the trace from both pins")
        XCTAssertEqual(f.session.status, "2 placements updated")
        XCTAssertTrue(f.store.canUndo)

        try f.store.undo()
        XCTAssertEqual(f.store.document.placements[f.a.id], originalA)
        XCTAssertEqual(f.store.document.placements[f.b.id], originalB)
        XCTAssertEqual(f.store.document.traces.first?.connectedPins, [f.pb])
        XCTAssertFalse(f.store.canUndo, "Both placements must be restored by a single undo")

        // Empty updates are ignored and add no undo step.
        f.session.moveMany([:], store: f.store)
        XCTAssertFalse(f.store.canUndo)
        XCTAssertEqual(f.store.document.placements[f.a.id], originalA)

        // Moving only the connected pin removes just that pin from connectedPins.
        f.session.moveMany([f.b.id: newB], store: f.store)
        XCTAssertEqual(f.store.document.placements[f.b.id], newB)
        XCTAssertEqual(f.store.document.placements[f.a.id], originalA)
        XCTAssertTrue(f.store.document.traces.first?.connectedPins.isEmpty ?? false)
        XCTAssertEqual(f.session.status, "Placement updated")
        XCTAssertTrue(f.store.canUndo)
    }

    func testRotateAndFlipActOnAllSelectedComponentsInOneUndoStep() throws {
        let f = try makeFixture()
        f.session.setSelection([.component(f.a.id), .component(f.b.id)],
                               primary: .component(f.a.id), store: f.store)

        f.session.rotate(store: f.store)
        XCTAssertEqual(f.store.document.placements[f.a.id]?.rotation, 90)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.rotation, 90)
        XCTAssertEqual(f.store.document.placements[f.a.id]?.bottom, false)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.bottom, false)
        XCTAssertTrue(f.store.document.traces.first?.connectedPins.isEmpty ?? false)
        XCTAssertTrue(f.store.canUndo)

        try f.store.undo()
        XCTAssertEqual(f.store.document.placements[f.a.id]?.rotation, 0)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.rotation, 0)
        XCTAssertEqual(f.store.document.traces.first?.connectedPins, [f.pb])
        XCTAssertFalse(f.store.canUndo)

        f.session.rotate(flip: true, store: f.store)
        XCTAssertEqual(f.store.document.placements[f.a.id]?.bottom, true)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.bottom, true)
        XCTAssertEqual(f.store.document.placements[f.a.id]?.rotation, 0)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.rotation, 0)

        try f.store.undo()
        XCTAssertEqual(f.store.document.placements[f.a.id]?.bottom, false)
        XCTAssertEqual(f.store.document.placements[f.b.id]?.bottom, false)
        XCTAssertFalse(f.store.canUndo)

        // Rotation wraps at 360° and only affects selected components.
        f.session.select(.component(f.a.id), store: f.store)
        for expected in [90.0, 180.0, 270.0, 0.0] {
            f.session.rotate(store: f.store)
            XCTAssertEqual(f.store.document.placements[f.a.id]?.rotation, expected)
            XCTAssertEqual(f.store.document.placements[f.b.id]?.rotation, 0)
        }

        // With nothing selected rotate is a no-op and records no undo step.
        f.session.select(nil, store: f.store)
        let before = f.store.document
        f.session.rotate(store: f.store)
        XCTAssertEqual(f.store.document, before)
        try f.store.undo()
        XCTAssertEqual(f.store.document.placements[f.a.id]?.rotation, 270,
                       "The no-op rotate must not have pushed another undo step")
        XCTAssertEqual(f.store.document.placements[f.b.id]?.rotation, 0)
    }

    func testDeleteSelectionRemovesPlacementsTracesViasAndPoursInOneStep() throws {
        let f = try makeFixture()
        let via = ECADVia(anchor: f.pa, position: .init(x: 20, y: 25))
        let pour = ECADPour(anchor: f.pa, layer: .topCopper,
                            boundary: [.init(x: 2, y: 2), .init(x: 12, y: 2),
                                       .init(x: 12, y: 12), .init(x: 2, y: 12)])
        try f.store.update { document in
            document.vias = [via]
            document.pours = [pour]
        }
        let traceSel = ECADPCBSelection.trace(f.traceID)
        let selection: Set<ECADPCBSelection> = [.component(f.a.id), traceSel, .via(via.id), .pour(pour.id)]
        f.session.setSelection(selection, primary: .component(f.a.id), store: f.store)

        f.session.deleteSelection(store: f.store)
        XCTAssertNil(f.store.document.placements[f.a.id])
        XCTAssertNotNil(f.store.document.placements[f.b.id])
        XCTAssertTrue(f.store.document.traces.isEmpty)
        XCTAssertTrue(f.store.document.vias.isEmpty)
        XCTAssertTrue(f.store.document.pours.isEmpty)
        XCTAssertEqual(f.store.document.components.count, 2,
                       "Deleting a placement leaves the schematic component in the document")
        XCTAssertNil(f.session.selection)
        XCTAssertTrue(f.session.multiSelection.isEmpty)
        XCTAssertEqual(f.session.status, "4 items removed")

        // One undo restores every deleted item together.
        try f.store.undo()
        XCTAssertEqual(f.store.document.placements[f.a.id], PCBPlacement(position: .init(x: 10, y: 25)))
        XCTAssertEqual(f.store.document.traces.count, 1)
        XCTAssertEqual(f.store.document.traces.first?.connectedPins, [f.pb])
        XCTAssertEqual(f.store.document.vias.count, 1)
        XCTAssertEqual(f.store.document.pours.count, 1)
        XCTAssertTrue(f.store.canUndo, "Only the delete step should be undone; the setup step remains")

        try f.store.undo()
        XCTAssertTrue(f.store.document.vias.isEmpty)
        XCTAssertTrue(f.store.document.pours.isEmpty)
        XCTAssertFalse(f.store.canUndo)

        // Deleting with an empty selection changes nothing.
        let before = f.store.document
        f.session.deleteSelection(store: f.store)
        XCTAssertEqual(f.store.document, before)
        XCTAssertFalse(f.store.canUndo)
    }
}

// MARK: - Fabrication warning heuristics

@MainActor
final class ECADManufacturingExportTests: XCTestCase {
    private func smdPart(_ name: String) -> ECADComponent {
        .init(designator: name, value: name,
              symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                         position: .init(x: 0, y: 0))]),
              footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                            size: .init(width: 1, height: 1))]))
    }

    func testCleanPlacedBoardNeedsNoFabricationWarning() throws {
        let a = smdPart("R1")
        var document = ECADDocument()
        document.components = [a]
        document.placements = [a.id: .init(position: .init(x: 40, y: 30))]
        let store = try ECADProjectStore(document: document)
        let snapshot = store.snapshot

        XCTAssertTrue(ECADBoardChecks.check(snapshot).isEmpty)
        XCTAssertTrue(snapshot.unplacedComponents.isEmpty)
        XCTAssertTrue(snapshot.airwires.isEmpty)
        XCTAssertTrue(snapshot.document.pours.isEmpty)
        XCTAssertFalse(ECADManufacturingExport.needsFabricationWarning(snapshot))

        let message = ECADManufacturingExport.warningMessage(snapshot)
        XCTAssertTrue(message.contains("0 current design-rule issues"), message)
        XCTAssertTrue(message.contains("0 unplaced components"), message)
        XCTAssertTrue(message.contains("0 pours"), message)
    }

    func testUnplacedComponentTriggersWarningOnAnOtherwiseCleanBoard() throws {
        let placed = smdPart("R1"), unplaced = smdPart("R2")
        var document = ECADDocument()
        document.components = [placed, unplaced]
        document.placements = [placed.id: .init(position: .init(x: 40, y: 30))]
        let store = try ECADProjectStore(document: document)
        let snapshot = store.snapshot

        XCTAssertEqual(snapshot.unplacedComponents, [unplaced.id])
        XCTAssertTrue(ECADBoardChecks.check(snapshot).isEmpty,
                      "The warning must come from the unplaced component, not from DRC issues")
        XCTAssertTrue(ECADManufacturingExport.needsFabricationWarning(snapshot))
        XCTAssertTrue(ECADManufacturingExport.warningMessage(snapshot).contains("1 unplaced"), 
                      ECADManufacturingExport.warningMessage(snapshot))
    }

    func testUnroutedConnectionTriggersWarning() throws {
        let a = smdPart("R1"), b = smdPart("R2")
        var document = ECADDocument()
        document.components = [a, b]
        document.placements = [a.id: .init(position: .init(x: 30, y: 30)),
                               b.id: .init(position: .init(x: 50, y: 30))]
        document.wires = [.init(from: .pin(PinReference(a.id, "1")), to: .pin(PinReference(b.id, "1")))]
        let store = try ECADProjectStore(document: document)
        let snapshot = store.snapshot

        XCTAssertEqual(snapshot.airwires.count, 1)
        XCTAssertTrue(snapshot.unplacedComponents.isEmpty)
        XCTAssertTrue(snapshot.document.pours.isEmpty)
        XCTAssertFalse(ECADBoardChecks.check(snapshot).isEmpty)
        XCTAssertTrue(ECADManufacturingExport.needsFabricationWarning(snapshot))
        XCTAssertTrue(ECADManufacturingExport.warningMessage(snapshot).contains("1 current design-rule"),
                      ECADManufacturingExport.warningMessage(snapshot))
    }

    func testPoursTriggerWarningEvenOnCleanBoard() throws {
        let a = smdPart("R1")
        var document = ECADDocument()
        document.components = [a]
        document.placements = [a.id: .init(position: .init(x: 40, y: 30))]
        document.pours = [.init(anchor: PinReference(a.id, "1"), layer: .topCopper,
                                boundary: [.init(x: 20, y: 15), .init(x: 60, y: 15),
                                           .init(x: 60, y: 45), .init(x: 20, y: 45)])]
        let store = try ECADProjectStore(document: document)
        let snapshot = store.snapshot

        XCTAssertEqual(snapshot.document.pours.count, 1)
        XCTAssertTrue(snapshot.unplacedComponents.isEmpty)
        XCTAssertTrue(snapshot.airwires.isEmpty)
        XCTAssertTrue(ECADBoardChecks.check(snapshot).isEmpty)
        XCTAssertTrue(ECADManufacturingExport.needsFabricationWarning(snapshot))
        XCTAssertTrue(ECADManufacturingExport.warningMessage(snapshot).contains("1 pours"),
                      ECADManufacturingExport.warningMessage(snapshot))
    }
}
