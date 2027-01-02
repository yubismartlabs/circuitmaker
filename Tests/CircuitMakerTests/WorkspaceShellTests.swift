import XCTest
import SwiftUI
import ECADCore
@testable import CircuitMaker

@MainActor
final class WorkspaceShellModelTests: XCTestCase {
    /// Returns an isolated defaults suite; callers clean it up with
    /// `defaults.removePersistentDomain(forName: suite)` in a `defer` block.
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "CircuitMakerTests.shell.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testDefaultsWhenNothingIsPersisted() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.workspace, .design)
        XCTAssertEqual(model.layout(), PanelLayout())
        XCTAssertEqual(model.layout().leftWidth, 250)
        XCTAssertEqual(model.layout().rightWidth, 294)
        XCTAssertEqual(model.layout().bottomHeight, 160)
        for panel in PanelKind.allCases {
            XCTAssertTrue(model.isPanelVisible(panel))
        }
        for section in ToolbarSection.allCases {
            XCTAssertTrue(model.isSectionVisible(section), "\(section) should start visible")
        }
        for kind in DetachedEditorKind.allCases {
            XCTAssertFalse(model.isDetached(kind))
        }
        XCTAssertEqual(model.resolvedSidebarTab(), .project)
        XCTAssertEqual(model.resolvedBottomTab(), .build)
        XCTAssertFalse(model.paletteVisible)
        XCTAssertFalse(model.toolbarCustomizerVisible)
    }

    func testLibraryWorkspaceDefaultsToFocusedLayout() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertTrue(model.isPanelVisible(.left))
        XCTAssertTrue(model.isPanelVisible(.right))
        XCTAssertFalse(model.isPanelVisible(.left, for: .library))
        XCTAssertFalse(model.isPanelVisible(.right, for: .library))
        XCTAssertFalse(model.isPanelVisible(.bottom, for: .library))

        model.togglePanel(.left, for: .library)
        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertTrue(reloaded.isPanelVisible(.left, for: .library))
        XCTAssertFalse(reloaded.isPanelVisible(.right, for: .library))
        XCTAssertFalse(reloaded.isPanelVisible(.bottom, for: .library))
        XCTAssertTrue(reloaded.isPanelVisible(.left))
    }

    func testWorkspaceLayoutsTabsAndToolbarPersistAcrossReloads() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = WorkspaceShellModel(defaults: defaults)
        first.selectWorkspace(.pcb)
        first.updateLayout { layout in
            layout.leftVisible = false
            layout.leftWidth = 320
            layout.rightWidth = 260
            layout.bottomHeight = 300
        }
        first.setSidebarTab(.layers)
        first.setBottomTab(.manufacturing)
        first.setSection(.simulation, visible: false)
        first.setSection(.commands, visible: false)
        first.setDetached(.pcb, true)

        let second = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(second.workspace, .pcb)
        let layout = second.layout()
        XCTAssertFalse(layout.leftVisible)
        XCTAssertTrue(layout.rightVisible)
        XCTAssertTrue(layout.bottomVisible)
        XCTAssertEqual(layout.leftWidth, 320)
        XCTAssertEqual(layout.rightWidth, 260)
        XCTAssertEqual(layout.bottomHeight, 300)
        XCTAssertEqual(second.resolvedSidebarTab(), .layers)
        XCTAssertEqual(second.resolvedBottomTab(), .manufacturing)
        XCTAssertTrue(second.isSectionVisible(.project))
        XCTAssertTrue(second.isSectionVisible(.edit))
        XCTAssertFalse(second.isSectionVisible(.simulation))
        XCTAssertFalse(second.isSectionVisible(.commands))
        XCTAssertTrue(second.isSectionVisible(.view))
        XCTAssertFalse(second.isDetached(.pcb), "Detached windows are intentionally session-only")
        XCTAssertTrue(first.isDetached(.pcb))
    }

    func testWorkspaceLayoutsAreIndependent() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        model.updateLayout(.design) { layout in
            layout.leftWidth = 300
            layout.bottomVisible = false
        }
        model.updateLayout(.schematic) { layout in
            layout.leftWidth = 210
            layout.leftVisible = false
        }

        let design = model.layout(for: .design)
        XCTAssertEqual(design.leftWidth, 300)
        XCTAssertFalse(design.bottomVisible)
        XCTAssertTrue(design.leftVisible)
        let schematic = model.layout(for: .schematic)
        XCTAssertEqual(schematic.leftWidth, 210)
        XCTAssertFalse(schematic.leftVisible)
        XCTAssertTrue(schematic.bottomVisible)
        XCTAssertEqual(model.layout(for: .pcb), PanelLayout())

        // `layout()` resolves the active workspace; switching workspaces switches layouts.
        XCTAssertEqual(model.layout().leftWidth, 300)
        model.selectWorkspace(.pcb)
        XCTAssertEqual(model.layout(), PanelLayout())
        model.selectWorkspace(.schematic)
        XCTAssertEqual(model.layout().leftWidth, 210)
    }

    func testInvalidTabSelectionsFallBackToWorkspaceDefaults() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        // Layers/Objects only exist in the PCB and 3D Board workspaces.
        model.setSidebarTab(.layers)
        XCTAssertEqual(model.resolvedSidebarTab(), .project)
        model.setSidebarTab(.objects, for: .board3D)
        XCTAssertEqual(model.resolvedSidebarTab(for: .board3D), .objects)
        XCTAssertEqual(model.resolvedSidebarTab(for: .pcb), .project)

        // DRC is only offered by the PCB and 3D Board workspaces.
        model.setBottomTab(.drc)
        XCTAssertEqual(model.resolvedBottomTab(), .build)
        model.setBottomTab(.drc, for: .pcb)
        XCTAssertEqual(model.resolvedBottomTab(for: .pcb), .drc)
        XCTAssertEqual(model.resolvedBottomTab(for: .design), .build)

        // Unknown raw values and empty defaults resolve to the first tab of each workspace.
        model.updateLayout(.design) { layout in
            layout.leftTab = "does-not-exist"
            layout.bottomTab = ""
        }
        XCTAssertEqual(model.resolvedSidebarTab(for: .design), .project)
        XCTAssertEqual(model.resolvedBottomTab(for: .design), .build)
        XCTAssertEqual(model.resolvedSidebarTab(for: .schematic), .project)
        XCTAssertEqual(model.resolvedBottomTab(for: .schematic), .erc)
        XCTAssertEqual(model.resolvedSidebarTab(for: .simulation), .project)
        XCTAssertEqual(model.resolvedBottomTab(for: .simulation), .simulation)
    }

    func testToolbarSectionVisibilityAndResetPersist() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        model.setSection(.edit, visible: false)
        XCTAssertFalse(model.isSectionVisible(.edit))
        XCTAssertTrue(model.isSectionVisible(.project))

        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertFalse(reloaded.isSectionVisible(.edit))
        XCTAssertTrue(reloaded.isSectionVisible(.view))

        // Hiding every section is a valid state and must survive a relaunch so the
        // "all sections hidden / Reset Toolbar" affordance is not silently undone.
        for section in ToolbarSection.allCases {
            reloaded.setSection(section, visible: false)
        }
        let hidden = WorkspaceShellModel(defaults: defaults)
        for section in ToolbarSection.allCases {
            XCTAssertFalse(hidden.isSectionVisible(section), "\(section) should stay hidden")
        }

        hidden.resetToolbar()
        for section in ToolbarSection.allCases {
            XCTAssertTrue(hidden.isSectionVisible(section))
        }
        let restored = WorkspaceShellModel(defaults: defaults)
        for section in ToolbarSection.allCases {
            XCTAssertTrue(restored.isSectionVisible(section), "\(section) should be restored after reset")
        }
    }

    func testPanelTogglesArePerWorkspace() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        model.togglePanel(.left)
        XCTAssertFalse(model.isPanelVisible(.left))
        XCTAssertTrue(model.isPanelVisible(.left, for: .schematic))

        model.togglePanel(.right, for: .schematic)
        XCTAssertFalse(model.isPanelVisible(.right, for: .schematic))
        XCTAssertTrue(model.isPanelVisible(.right))

        model.togglePanel(.bottom, for: .pcb)
        XCTAssertFalse(model.isPanelVisible(.bottom, for: .pcb))
        XCTAssertTrue(model.isPanelVisible(.bottom))
        model.togglePanel(.bottom, for: .pcb)
        XCTAssertTrue(model.isPanelVisible(.bottom, for: .pcb))

        model.togglePanel(.left)
        XCTAssertTrue(model.isPanelVisible(.left))
        XCTAssertEqual(model.isPanelVisible(.left, for: .design), model.isPanelVisible(.left))
    }

    func testDetachedSetAndBindingsWriteThrough() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        model.setDetached(.schematic, true)
        XCTAssertTrue(model.isDetached(.schematic))
        XCTAssertFalse(model.isDetached(.pcb))
        model.setDetached(.pcb, true)
        model.setDetached(.schematic, false)
        XCTAssertFalse(model.isDetached(.schematic))
        XCTAssertTrue(model.isDetached(.pcb))
        model.setDetached(.schematic, false)
        model.setDetached(.pcb, false)
        XCTAssertFalse(model.isDetached(.schematic))
        XCTAssertFalse(model.isDetached(.pcb))

        let width = model.layoutBinding(\.leftWidth)
        XCTAssertEqual(width.wrappedValue, 250)
        width.wrappedValue = 333
        XCTAssertEqual(model.layout().leftWidth, 333)

        let tab = model.binding(.schematic, \.leftTab)
        tab.wrappedValue = SidebarTab.library.rawValue
        XCTAssertEqual(model.layout(for: .schematic).leftTab, SidebarTab.library.rawValue)
        XCTAssertEqual(model.layout(for: .design).leftTab, SidebarTab.project.rawValue)

        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(reloaded.layout(for: .design).leftWidth, 333)
        XCTAssertEqual(reloaded.layout(for: .schematic).leftTab, SidebarTab.library.rawValue)
        XCTAssertEqual(reloaded.resolvedSidebarTab(for: .schematic), .library)
    }

    func testMalformedPersistedPayloadFallsBackToDefaults() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(Data("not json".utf8), forKey: "CircuitMaker.workspace.shell.v2")
        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.workspace, .design)
        XCTAssertEqual(model.layout(), PanelLayout())
        for section in ToolbarSection.allCases {
            XCTAssertTrue(model.isSectionVisible(section))
        }
    }
}

final class PanelLayoutTests: XCTestCase {
    func testDefaultsAndRanges() {
        XCTAssertEqual(PanelLayout.leftWidthRange, 190...360)
        XCTAssertEqual(PanelLayout.rightWidthRange, 232...420)
        XCTAssertEqual(PanelLayout.bottomHeightRange, 110...420)

        let layout = PanelLayout()
        XCTAssertEqual(layout.leftWidth, 250)
        XCTAssertEqual(layout.rightWidth, 294)
        XCTAssertEqual(layout.bottomHeight, 160)
        XCTAssertTrue(layout.leftVisible)
        XCTAssertTrue(layout.rightVisible)
        XCTAssertTrue(layout.bottomVisible)
    }

    func testResizeLeftClampsToRange() {
        var layout = PanelLayout()
        layout.resizeLeft(by: 30)
        XCTAssertEqual(layout.leftWidth, 280)
        layout.resizeLeft(by: 1000)
        XCTAssertEqual(layout.leftWidth, 360)
        layout.resizeLeft(by: -1000)
        XCTAssertEqual(layout.leftWidth, 190)
        layout.resizeLeft(by: 24)
        XCTAssertEqual(layout.leftWidth, 214)
    }

    func testResizeRightUsesDividerDeltaAndClamps() {
        var layout = PanelLayout()
        // Dragging the right divider to the right shrinks the inspector.
        layout.resizeRight(by: 20)
        XCTAssertEqual(layout.rightWidth, 274)
        layout.resizeRight(by: -1000)
        XCTAssertEqual(layout.rightWidth, 420)
        layout.resizeRight(by: 1000)
        XCTAssertEqual(layout.rightWidth, 232)
        layout.resizeRight(by: -12)
        XCTAssertEqual(layout.rightWidth, 244)
    }

    func testResizeBottomClampsToRange() {
        var layout = PanelLayout()
        layout.resizeBottom(by: 30)
        XCTAssertEqual(layout.bottomHeight, 190)
        layout.resizeBottom(by: 1000)
        XCTAssertEqual(layout.bottomHeight, 420)
        layout.resizeBottom(by: -1000)
        XCTAssertEqual(layout.bottomHeight, 110)
        layout.resizeBottom(by: 34)
        XCTAssertEqual(layout.bottomHeight, 144)
    }

    func testResizeHelpersAreIndependent() {
        var layout = PanelLayout()
        layout.resizeLeft(by: 40)
        layout.resizeRight(by: 30)
        layout.resizeBottom(by: 50)
        XCTAssertEqual(layout.leftWidth, 290)
        XCTAssertEqual(layout.rightWidth, 264)
        XCTAssertEqual(layout.bottomHeight, 210)
        XCTAssertTrue(layout.leftVisible)
        XCTAssertTrue(layout.rightVisible)
        XCTAssertTrue(layout.bottomVisible)
    }
}

@MainActor
final class SchematicEditorStateTests: XCTestCase {
    func testSelectionHelpersKeepMultiSelectionAndPrimaryInSync() throws {
        let state = SchematicEditorState()
        let a = UUID(), b = UUID(), wire = UUID()
        let pin = PinReference(a, "1")

        state.selectOnly(.component(a))
        XCTAssertEqual(state.selection, .component(a))
        XCTAssertEqual(state.multiSelection, [.component(a)])
        XCTAssertEqual(state.selectedComponents, [a])

        // Toggling an unselected item adds it and makes it primary.
        state.toggle(.component(b))
        XCTAssertEqual(state.selection, .component(b))
        XCTAssertEqual(state.multiSelection, [.component(a), .component(b)])
        XCTAssertEqual(Set(state.selectedComponents), [a, b])

        // Non-component selections are excluded from selectedComponents.
        state.toggle(.wire(wire))
        XCTAssertEqual(state.selection, .wire(wire))
        XCTAssertEqual(Set(state.multiSelection), [.component(a), .component(b), .wire(wire)])
        XCTAssertEqual(Set(state.selectedComponents), [a, b])

        // Removing the primary promotes another selected item.
        state.toggle(.wire(wire))
        XCTAssertEqual(Set(state.multiSelection), [.component(a), .component(b)])
        XCTAssertTrue(state.multiSelection.contains(try XCTUnwrap(state.selection)))

        // Removing a non-primary keeps the current primary.
        state.setSelection([.component(a), .component(b)], primary: .component(b))
        XCTAssertEqual(state.selection, .component(b))
        state.toggle(.component(a))
        XCTAssertEqual(state.multiSelection, [.component(b)])
        XCTAssertEqual(state.selection, .component(b))

        // Removing the last selected item clears the selection entirely.
        state.toggle(.component(b))
        XCTAssertTrue(state.multiSelection.isEmpty)
        XCTAssertNil(state.selection)
        XCTAssertTrue(state.selectedComponents.isEmpty)

        // setSelection honours an explicit primary contained in the set.
        state.setSelection([.component(a), .component(b), .pin(pin)], primary: .pin(pin))
        XCTAssertEqual(state.selection, .pin(pin))
        XCTAssertEqual(Set(state.multiSelection), [.component(a), .component(b), .pin(pin)])
        XCTAssertEqual(Set(state.selectedComponents), [a, b])

        // An omitted or foreign primary preserves the current primary when still selected.
        state.setSelection([.component(a), .component(b), .pin(pin)], primary: nil)
        XCTAssertEqual(state.selection, .pin(pin))
        state.setSelection([.component(a), .component(b), .pin(pin)], primary: .wire(UUID()))
        XCTAssertEqual(state.selection, .pin(pin))

        // Otherwise a member of the new set becomes primary.
        state.setSelection([.component(a), .wire(wire)], primary: .component(b))
        XCTAssertEqual(state.multiSelection, [.component(a), .wire(wire)])
        XCTAssertTrue(state.multiSelection.contains(try XCTUnwrap(state.selection)))
        XCTAssertEqual(state.selectedComponents, [a])

        // Selecting nil and clearing both reset selection state.
        state.selectOnly(nil)
        XCTAssertNil(state.selection)
        XCTAssertTrue(state.multiSelection.isEmpty)
        state.setSelection([.component(a), .component(b)], primary: .component(a))
        state.clearSelection()
        XCTAssertNil(state.selection)
        XCTAssertTrue(state.multiSelection.isEmpty)
        XCTAssertTrue(state.selectedComponents.isEmpty)
    }

    func testNavigateSwitchesSheetClearsSelectionAndRequestsFit() {
        let state = SchematicEditorState()
        let sheet = UUID(), component = UUID()
        state.tool = .wire
        state.selectOnly(.component(component))
        let fitBefore = state.fitRequest
        let zoomBefore = state.zoomRequest
        let zoomToSelectionBefore = state.zoomToSelectionRequest

        state.navigate(sheet)
        XCTAssertEqual(state.sheet, sheet)
        XCTAssertEqual(state.tool, .select)
        XCTAssertNil(state.selection)
        XCTAssertTrue(state.multiSelection.isEmpty)
        XCTAssertEqual(state.fitRequest, fitBefore + 1)
        XCTAssertEqual(state.zoomRequest, zoomBefore)
        XCTAssertEqual(state.zoomToSelectionRequest, zoomToSelectionBefore)
    }

    func testRequestCountersAndPendingPlacementCancellation() {
        let state = SchematicEditorState()
        XCTAssertEqual(state.fitRequest, 0)
        XCTAssertEqual(state.zoomRequest, 0)
        XCTAssertEqual(state.zoomToSelectionRequest, 0)

        state.requestFit()
        state.requestFit()
        XCTAssertEqual(state.fitRequest, 2)
        state.requestZoomIn()
        XCTAssertEqual(state.zoomRequest, 1)
        state.requestZoomOut()
        state.requestZoomOut()
        XCTAssertEqual(state.zoomRequest, -1)
        state.requestZoomToSelection()
        XCTAssertEqual(state.zoomToSelectionRequest, 1)

        state.pendingKind = .led
        XCTAssertEqual(state.pendingKind, .led)
        state.cancelPendingPlacement()
        XCTAssertNil(state.pendingKind)
        XCTAssertNil(state.pendingDefinition)
    }

    func testResetForNewDocumentClearsTransientStateAndCamera() {
        let state = SchematicEditorState()
        let sheet = UUID(), component = UUID()
        state.sheet = sheet
        state.tool = .label
        state.selectOnly(.component(component))
        state.status = "Routing"
        state.pendingKind = .led
        state.camera.center = ECADPoint(x: 12, y: 34)
        state.camera.scale = 18
        state.camera.sheet = sheet
        let fitBefore = state.fitRequest
        let zoomBefore = state.zoomRequest
        let zoomToSelectionBefore = state.zoomToSelectionRequest

        state.resetForNewDocument()
        XCTAssertEqual(state.sheet, ECADSheet.rootID)
        XCTAssertEqual(state.tool, .select)
        XCTAssertNil(state.selection)
        XCTAssertTrue(state.multiSelection.isEmpty)
        XCTAssertEqual(state.status, "Ready")
        XCTAssertNil(state.pendingKind)
        XCTAssertNil(state.pendingDefinition)
        XCTAssertNil(state.camera.center)
        XCTAssertNil(state.camera.scale)
        XCTAssertEqual(state.fitRequest, fitBefore + 1)
        XCTAssertEqual(state.zoomRequest, zoomBefore)
        XCTAssertEqual(state.zoomToSelectionRequest, zoomToSelectionBefore)
    }

    func testCanvasCameraIsSharedAcrossHostsAndResetForNewDocument() {
        let state = SchematicEditorState()
        let integratedHost = state.camera
        let detachedHost = state.camera
        XCTAssertTrue(integratedHost === detachedHost, "Both hosts must observe the same camera")

        integratedHost.center = ECADPoint(x: 20, y: 30)
        integratedHost.scale = 14.5
        integratedHost.sheet = ECADSheet.rootID
        XCTAssertEqual(detachedHost.center, ECADPoint(x: 20, y: 30))
        XCTAssertEqual(detachedHost.scale, 14.5)
        XCTAssertEqual(detachedHost.sheet, ECADSheet.rootID)

        state.resetForNewDocument()
        XCTAssertNil(detachedHost.center)
        XCTAssertNil(detachedHost.scale)
        // Separate state instances start with independent cameras.
        let other = SchematicEditorState()
        XCTAssertFalse(other.camera === integratedHost)
        XCTAssertNil(other.camera.center)
        XCTAssertNil(other.camera.scale)
    }
}
