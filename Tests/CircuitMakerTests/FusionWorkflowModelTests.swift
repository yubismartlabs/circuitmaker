import XCTest
import ECADCore
@testable import CircuitMaker

@MainActor
final class FusionWorkflowModelTests: XCTestCase {
    private func isolatedShell() -> (shell: WorkspaceShellModel, defaults: UserDefaults, suite: String) {
        let suite = "CircuitMakerTests.workflow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (WorkspaceShellModel(defaults: defaults), defaults, suite)
    }

    private func part(_ designator: String, value: String = "1k", sheet: UUID = ECADSheet.rootID) -> ECADComponent {
        ECADComponent(
            designator: designator, value: value,
            symbol: .init(pins: [.init(pinNumber: "1", pinName: "P", electricalType: .passive,
                                       position: .init(x: 0, y: 0))]),
            footprint: .init(pads: [.init(padNumber: "1", position: .init(x: 0, y: 0),
                                          size: .init(width: 1, height: 1))]),
            sheetID: sheet, schematicPosition: .init(x: 0, y: 0)
        )
    }

    // MARK: Schematic → PCB sync lifecycle

    func testApplySyncPreservesPlacementAndRoutingAndRetainsConflicts() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        let a = part("R1"), b = part("R2"), c = part("R3")
        let pa = PinReference(a.id, "1"), pb = PinReference(b.id, "1"), pc = PinReference(c.id, "1")
        let placements: [UUID: PCBPlacement] = [
            a.id: .init(position: .init(x: 10, y: 10)),
            b.id: .init(position: .init(x: 25, y: 10)),
            c.id: .init(position: .init(x: 40, y: 10))
        ]
        let trace = ECADTrace(anchor: pa, layer: .topCopper, width: 0.4,
                              points: [.init(x: 10, y: 10), .init(x: 25, y: 10)],
                              connectedPins: [pb])
        try model.ecad.update { d in
            d = ECADDocument()
            d.components = [a, b, c]
            d.placements = placements
            d.wires = [.init(from: .pin(pa), to: .pin(pb))]
            d.labels = [.init(name: "SIG", endpoint: .pin(pa))]
            d.traces = [trace]
        }
        model.resetSyncBaseline()
        XCTAssertNotNil(model.syncBaseline)
        XCTAssertTrue(model.syncPlan.isEmpty)
        XCTAssertTrue(model.lastSyncConflicts.isEmpty)

        // Rewire R1 from R2 to R3 in the schematic; the routed connection to R2 is stale.
        try model.ecad.update { d in
            d.wires = [.init(from: .pin(pa), to: .pin(pc))]
            d.labels = [.init(name: "NEW", endpoint: .pin(pa))]
        }
        let plan = model.syncPlan
        XCTAssertTrue(plan.addedNets.contains { $0.name == "NEW" }, "\(plan.addedNets)")
        XCTAssertTrue(plan.removedNets.contains { $0.name == "SIG" }, "\(plan.removedNets)")
        XCTAssertTrue(plan.conflicts.contains { $0.kind == .staleConnection && $0.componentID == b.id })
        XCTAssertTrue(plan.hasLogicalChanges)

        model.showingSyncReview = true
        model.applySyncToPCB()
        XCTAssertFalse(model.showingSyncReview)
        XCTAssertNil(model.error)
        XCTAssertTrue(model.syncPlan.isEmpty, "The applied baseline matches the current schematic")
        XCTAssertEqual(model.lastSyncConflicts, plan.conflicts)
        XCTAssertTrue(model.pcb.status.contains("Updated PCB from schematic"), model.pcb.status)

        // Placement and physical copper are preserved; only the stale logical link is detached.
        XCTAssertEqual(model.ecad.document.placements, placements)
        XCTAssertEqual(model.ecad.document.traces.count, 1)
        XCTAssertEqual(model.ecad.document.traces.first?.points, trace.points)
        XCTAssertEqual(model.ecad.document.traces.first?.layer, .topCopper)
        XCTAssertEqual(model.ecad.document.traces.first?.width, 0.4)
        XCTAssertEqual(model.ecad.document.traces.first?.anchor, pa)
        XCTAssertEqual(model.ecad.document.traces.first?.connectedPins, [])

        // Starting a fresh baseline clears the conflict notice.
        model.resetSyncBaseline()
        XCTAssertTrue(model.lastSyncConflicts.isEmpty)
        XCTAssertTrue(model.syncPlan.isEmpty)
    }

    func testApplyingLogicalOnlySyncUpdatesBaselineWithoutTouchingDocument() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        let a = part("R1", value: "1k")
        try model.ecad.update { d in
            d = ECADDocument()
            d.components = [a]
            d.placements = [a.id: .init(position: .init(x: 12, y: 18))]
        }
        model.resetSyncBaseline()
        let before = model.ecad.document

        try model.ecad.update { $0.components[0].value = "22k" }
        XCTAssertEqual(model.syncPlan.modifiedComponents.map(\.designator), ["R1"])
        XCTAssertTrue(model.ecad.canUndo)

        // A logical-only sync changes the baseline without adding a redundant document edit.
        let edited = model.ecad.document
        model.applySyncToPCB()
        XCTAssertNil(model.error)
        XCTAssertTrue(model.syncPlan.isEmpty)
        XCTAssertTrue(model.lastSyncConflicts.isEmpty)
        XCTAssertEqual(model.ecad.document, edited)
        XCTAssertEqual(model.ecad.document.placements, before.placements)
        XCTAssertEqual(model.ecad.document.components.first { $0.id == a.id }?.value, "22k")
        try model.ecad.undo()
        XCTAssertEqual(model.ecad.document.components.first { $0.id == a.id }?.value, "1k",
                       "The sync must not add its own undo step")
    }

    // MARK: Cross-probing and navigation

    func testCrossProbeSelectsComponentsSheetsAndBoardPlacements() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        let power = ECADSheet(name: "Power")
        let a = part("U1", sheet: power.id)
        let b = part("R1")
        try model.ecad.update { d in
            d = ECADDocument()
            d.sheets.append(power)
            d.components = [a, b]
            d.placements = [a.id: .init(position: .init(x: 12, y: 13)),
                            b.id: .init(position: .init(x: 30, y: 20))]
        }

        model.showComponentInPCB(a.id)
        XCTAssertEqual(model.shell.workspace, .pcb)
        XCTAssertEqual(model.pcb.multiSelection, [.component(a.id)])
        XCTAssertEqual(model.ecad.probe?.target, .component(a.id))
        XCTAssertEqual(model.pcb.focusPoint, ECADPoint(x: 12, y: 13))

        let zoomsBefore = model.schematic.zoomToSelectionRequest
        model.showComponentInSchematic(a.id)
        XCTAssertEqual(model.shell.workspace, .schematic)
        XCTAssertEqual(model.schematic.sheet, power.id)
        XCTAssertEqual(model.schematic.selection, .component(a.id))
        XCTAssertEqual(model.ecad.probe?.target, .component(a.id))
        XCTAssertEqual(model.schematic.zoomToSelectionRequest, zoomsBefore + 1)

        // Unknown component IDs are ignored.
        model.showComponentInPCB(UUID())
        XCTAssertEqual(model.shell.workspace, .schematic)
        model.showComponentInSchematic(UUID())
        XCTAssertEqual(model.shell.workspace, .schematic)

        // Selecting a net toggles the PCB probe and status summary.
        model.shell.selectWorkspace(.design)
        model.showDRC()
        XCTAssertEqual(model.shell.workspace, .pcb)
        XCTAssertEqual(model.shell.resolvedBottomTab(), .drc)
        model.showERC()
        XCTAssertEqual(model.shell.workspace, .schematic)
        XCTAssertEqual(model.shell.resolvedBottomTab(), .erc)

        // Simulation navigation is available once the circuit has a runnable part.
        model.circuit = Circuit.example()
        model.showBottomTab(.waveforms)
        XCTAssertEqual(model.shell.workspace, .simulation)
        XCTAssertTrue(model.shell.layout().bottomVisible)
        XCTAssertEqual(model.shell.resolvedBottomTab(), .waveforms)

        model.showLibraryDocument()
        XCTAssertEqual(model.shell.workspace, .library)
        XCTAssertTrue(model.shell.isDocumentOpen(.library))
        XCTAssertEqual(model.shell.activeDocument, .library)
    }

    // MARK: Local library indicator

    func testLocalLibraryChangesClearWhenLibraryIsViewed() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        XCTAssertFalse(model.hasLocalLibraryChanges)
        model.noteLocalLibraryChange()
        XCTAssertTrue(model.hasLocalLibraryChanges)
        model.markLibraryViewed()
        XCTAssertFalse(model.hasLocalLibraryChanges)

        // Repeated changes stay flagged until the Library tab is viewed again.
        model.noteLocalLibraryChange()
        model.noteLocalLibraryChange()
        XCTAssertTrue(model.hasLocalLibraryChanges)
        model.markLibraryViewed()
        XCTAssertFalse(model.hasLocalLibraryChanges)

        // Opening the Library document marks it viewed.
        model.noteLocalLibraryChange()
        model.showLibraryDocument()
        XCTAssertEqual(model.shell.workspace, .library)
        XCTAssertFalse(model.hasLocalLibraryChanges)
    }

    // MARK: Simulation state

    func testPauseRetainsWaveformsAndLevelsWhileStopClearsThem() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        model.state = "Running"
        model.waveformHistory = [["D0": 1.0], ["D0": 0.0], ["D0": 0.5]]
        model.levels = ["D0": 0.5, "D1": 1.0]
        model.serial = "tick"

        model.pause()
        XCTAssertEqual(model.state, "Paused")
        XCTAssertEqual(model.waveformHistory.count, 3)
        XCTAssertEqual(model.levels["D0"], 0.5)
        XCTAssertEqual(model.serial, "tick")

        model.simulationProbeVisible = true
        model.stop()
        XCTAssertEqual(model.state, "Stopped")
        XCTAssertTrue(model.waveformHistory.isEmpty)
        XCTAssertTrue(model.levels.isEmpty)
        XCTAssertTrue(model.simulationProbeVisible, "The probe overlay preference is independent of the run")
    }

    // MARK: Editor tools, annotations, and notes

    func testToolHelpersAnnotateAndPCBAnnotationSelection() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        model.setSchematicTool(.ground)
        XCTAssertEqual(model.schematic.tool, .ground)
        XCTAssertTrue(model.schematic.status.contains("GND"), model.schematic.status)
        model.setSchematicTool(.junction)
        XCTAssertEqual(model.schematic.tool, .junction)
        model.setSchematicTool(.text)
        XCTAssertEqual(model.schematic.tool, .text)
        model.setSchematicTool(.select)
        XCTAssertEqual(model.schematic.tool, .select)
        XCTAssertEqual(model.schematic.status, "Ready")

        model.setPCBTool(.keepout)
        XCTAssertEqual(model.pcb.tool, .keepout)
        XCTAssertTrue(model.pcb.status.lowercased().contains("keepout"))
        model.setPCBTool(.dimension)
        XCTAssertEqual(model.pcb.tool, .dimension)
        XCTAssertTrue(model.pcb.status.lowercased().contains("dimension"))
        model.setPCBTool(.via)
        XCTAssertTrue(model.pcb.status.lowercased().contains("via"))
        model.setPCBTool(.select)
        XCTAssertEqual(model.pcb.status, "Ready")

        let r1 = part("R5"), r2 = part("R9"), c1 = part("C2")
        try model.ecad.update { d in
            d = ECADDocument()
            d.components = [r1, r2, c1]
        }
        model.annotateDesignators()
        XCTAssertNil(model.error)
        let mapped = Dictionary(uniqueKeysWithValues: model.ecad.components.map { ($0.id, $0.designator) })
        XCTAssertEqual(mapped[r1.id], "R1")
        XCTAssertEqual(mapped[r2.id], "R2")
        XCTAssertEqual(mapped[c1.id], "C1")
        XCTAssertTrue(model.schematic.status.contains("annotated"), model.schematic.status)

        let keepout = ECADKeepout(layer: .topCopper,
                                  boundary: [.init(x: 0, y: 0), .init(x: 4, y: 0),
                                             .init(x: 4, y: 4), .init(x: 0, y: 4)])
        let dimension = ECADDimension(start: .init(x: 0, y: 0), end: .init(x: 10, y: 0))
        try model.ecad.update { d in
            d.keepouts = [keepout]
            d.dimensions = [dimension]
        }
        model.setPCBTool(.select)
        model.pcb.setSelection([.keepout(keepout.id)], primary: .keepout(keepout.id), store: model.ecad)
        XCTAssertEqual(model.pcb.effectiveSelection, [.keepout(keepout.id)])
        model.pcb.deleteSelection(store: model.ecad)
        XCTAssertTrue(model.ecad.document.keepouts.isEmpty)
        XCTAssertEqual(model.ecad.document.dimensions.map(\.id), [dimension.id])
        XCTAssertTrue(model.pcb.effectiveSelection.isEmpty)

        // Externally removing a selected annotation prunes the stale selection.
        model.pcb.setSelection([.dimension(dimension.id)], primary: .dimension(dimension.id), store: model.ecad)
        try model.ecad.update { $0.dimensions = [] }
        model.pcb.changed(model.ecad)
        XCTAssertTrue(model.pcb.effectiveSelection.isEmpty)

        // Deleting a schematic text note is undoable.
        let note = ECADTextNote(text: "Power supply", position: .init(x: 3, y: 4))
        try model.ecad.update { $0.textNotes = [note] }
        try ECADActions.delete([.textNote(note.id)], store: model.ecad)
        XCTAssertTrue(model.ecad.document.textNotes.isEmpty)
        try model.ecad.undo()
        XCTAssertEqual(model.ecad.document.textNotes, [note])
    }
}
