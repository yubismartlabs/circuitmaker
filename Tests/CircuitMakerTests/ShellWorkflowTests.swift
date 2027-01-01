import XCTest
import ECADCore
@testable import CircuitMaker

@MainActor
final class ShellDocumentWorkflowTests: XCTestCase {
    private func makeDefaults() -> (defaults: UserDefaults, suite: String) {
        let suite = "CircuitMakerTests.shellworkflow.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testOpenActivateAndCloseDocumentTabs() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.openDocuments, [.project])
        XCTAssertEqual(model.activeDocument, .project)
        XCTAssertFalse(model.canCloseDocument(.project))
        model.closeDocument(.project)
        XCTAssertEqual(model.openDocuments, [.project], "The Project tab is pinned")

        model.openDocument(.schematic)
        XCTAssertEqual(model.openDocuments, [.project, .schematic])
        XCTAssertEqual(model.workspace, .schematic)
        XCTAssertTrue(model.canCloseDocument(.schematic))

        model.openDocument(.pcb)
        model.openDocument(.library)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .library])
        XCTAssertEqual(model.workspace, .library)
        XCTAssertEqual(model.activeDocument, .library)

        // Opening an already-open document activates it without adding a duplicate tab.
        model.openDocument(.schematic)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .library])
        XCTAssertEqual(model.workspace, .schematic)

        // Closing an inactive tab keeps the active workspace.
        model.closeDocument(.pcb)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .library])
        XCTAssertEqual(model.workspace, .schematic)

        // Closing the active tab activates its right-hand neighbour.
        model.closeDocument(.schematic)
        XCTAssertEqual(model.openDocuments, [.project, .library])
        XCTAssertEqual(model.workspace, .library)

        // Closing the last closable tab falls back to the pinned Project tab.
        model.closeDocument(.library)
        XCTAssertEqual(model.openDocuments, [.project])
        XCTAssertEqual(model.workspace, .design)
        model.closeDocument(.library)
        XCTAssertEqual(model.openDocuments, [.project])

        // Tab state persists across reloads.
        model.openDocument(.board3D)
        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(reloaded.openDocuments, [.project, .board3D])
        XCTAssertEqual(reloaded.workspace, .board3D)
        XCTAssertEqual(reloaded.activeDocument, .board3D)
    }

    func testActivateDocumentAndNeighbourSelectionForMiddleTabs() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        for document in [DesignDocumentKind.schematic, .pcb, .simulation] {
            model.openDocument(document)
        }
        XCTAssertEqual(model.workspace, .simulation)

        model.activateDocument(.pcb)
        XCTAssertEqual(model.workspace, .pcb)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .simulation])
        model.activateDocument(.pcb)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .simulation])

        // Closing a middle tab activates the tab that shifts into its index.
        model.closeDocument(.pcb)
        XCTAssertEqual(model.workspace, .simulation)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .simulation])

        // Activating a document that is not open yet reopens it.
        model.activateDocument(.library)
        XCTAssertEqual(model.workspace, .library)
        XCTAssertTrue(model.openDocuments.contains(.library))
    }

    func testRibbonAndBrowserSectionExpansionPersist() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertTrue(model.ribbonVisible)
        for section in DesignBrowserSection.allCases {
            XCTAssertEqual(model.isBrowserSectionExpanded(section),
                           DesignBrowserSection.defaultExpanded.contains(section))
        }

        model.toggleRibbon()
        XCTAssertFalse(model.ribbonVisible)
        model.setBrowserSection(.libraries, expanded: true)
        model.setBrowserSection(.project, expanded: false)
        model.toggleBrowserSection(.manufacturing)
        model.setBrowserSection(.schematics, expanded: false)

        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertFalse(reloaded.ribbonVisible)
        XCTAssertTrue(reloaded.isBrowserSectionExpanded(.libraries))
        XCTAssertFalse(reloaded.isBrowserSectionExpanded(.project))
        XCTAssertTrue(reloaded.isBrowserSectionExpanded(.manufacturing))
        XCTAssertFalse(reloaded.isBrowserSectionExpanded(.schematics))
        XCTAssertFalse(reloaded.isBrowserSectionExpanded(.simulation))

        reloaded.toggleRibbon()
        XCTAssertTrue(reloaded.ribbonVisible)
        XCTAssertTrue(WorkspaceShellModel(defaults: defaults).ribbonVisible)
    }

    func testPersistedShellPayloadSanitizesDocumentsRibbonAndSections() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let payload = """
        {"workspace":"board3D","layouts":{},"toolbarSections":["project","view"],\
        "openDocuments":["pcb","pcb","bogus","library"],"ribbonVisible":false,\
        "expandedBrowserSections":["pcb","pcb","bogus"]}
        """
        defaults.set(Data(payload.utf8), forKey: "CircuitMaker.workspace.shell.v2")
        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.workspace, .board3D)
        XCTAssertEqual(model.openDocuments, [.project, .pcb, .library, .board3D])
        XCTAssertFalse(model.ribbonVisible)
        XCTAssertEqual(model.expandedBrowserSections, ["pcb"])
        XCTAssertTrue(model.isSectionVisible(.project))
        XCTAssertTrue(model.isSectionVisible(.view))
        XCTAssertFalse(model.isSectionVisible(.edit))
        XCTAssertTrue(model.isBrowserSectionExpanded(.pcb))
        XCTAssertFalse(model.isBrowserSectionExpanded(.project))
    }

    func testLegacyShellPayloadWithoutDocumentOrRibbonFieldsUsesDefaults() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let payload = #"{"workspace":"pcb","layouts":{},"toolbarSections":["project","edit","simulation","workspace","commands","view"]}"#
        defaults.set(Data(payload.utf8), forKey: "CircuitMaker.workspace.shell.v2")
        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.workspace, .pcb)
        XCTAssertEqual(model.openDocuments, [.project, .pcb])
        XCTAssertTrue(model.ribbonVisible)
        XCTAssertEqual(model.expandedBrowserSections, Set(DesignBrowserSection.defaultExpanded.map(\.rawValue)))
    }

    func testMoveDocumentReordersTabsAndKeepsProjectPinned() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let model = WorkspaceShellModel(defaults: defaults)
        for document in [DesignDocumentKind.schematic, .pcb, .board3D, .simulation] {
            model.openDocument(document)
        }
        model.activateDocument(.pcb)
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .board3D, .simulation])

        // The Project tab cannot move and no other tab can move before it.
        XCTAssertFalse(model.canMoveDocument(.project, by: 1))
        XCTAssertFalse(model.moveDocument(.project, by: 1))
        XCTAssertFalse(model.canMoveDocument(.schematic, by: -1))
        XCTAssertFalse(model.moveDocument(.schematic, by: -1))
        XCTAssertFalse(model.moveDocument(.simulation, to: .project))
        XCTAssertFalse(model.moveDocument(.pcb, to: .pcb))
        XCTAssertFalse(model.moveDocument(.library, to: .pcb))
        XCTAssertEqual(model.openDocuments, [.project, .schematic, .pcb, .board3D, .simulation])

        // Relative move right swaps with the next tab; active workspace is unchanged.
        XCTAssertTrue(model.canMoveDocument(.schematic, by: 1))
        XCTAssertTrue(model.moveDocument(.schematic, by: 1))
        XCTAssertEqual(model.openDocuments, [.project, .pcb, .schematic, .board3D, .simulation])
        XCTAssertEqual(model.workspace, .pcb)
        XCTAssertFalse(model.canMoveDocument(.simulation, by: 1))
        XCTAssertFalse(model.moveDocument(.simulation, by: 1))

        // Dragging a later tab onto an earlier tab inserts before the target.
        XCTAssertTrue(model.moveDocument(.simulation, to: .pcb))
        XCTAssertEqual(model.openDocuments, [.project, .simulation, .pcb, .schematic, .board3D])

        // Dragging an earlier tab onto a later tab inserts after the target.
        XCTAssertTrue(model.moveDocument(.simulation, to: .board3D))
        XCTAssertEqual(model.openDocuments, [.project, .pcb, .schematic, .board3D, .simulation])

        // The new order persists across launches.
        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(reloaded.openDocuments, [.project, .pcb, .schematic, .board3D, .simulation])
        XCTAssertEqual(reloaded.workspace, .pcb)
    }

    func testPersistedProjectTabIsAlwaysFirst() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let payload = """
        {"workspace":"pcb","layouts":{},"toolbarSections":["project","edit","simulation","workspace","commands","view"],\
        "openDocuments":["library","project","pcb"]}
        """
        defaults.set(Data(payload.utf8), forKey: "CircuitMaker.workspace.shell.v2")
        let model = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(model.openDocuments, [.project, .library, .pcb])
    }

    func testPrimaryWorkspacesMatchMenuShortcuts() {
        XCTAssertEqual(AppWorkspace.primaryWorkspaces, [.design, .schematic, .pcb, .board3D, .simulation])
        XCTAssertFalse(AppWorkspace.primaryWorkspaces.contains(.library))
        XCTAssertTrue(AppWorkspace.allCases.contains(.library))
    }
}
