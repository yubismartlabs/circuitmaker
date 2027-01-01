import XCTest
import ECADCore
@testable import CircuitMaker

@MainActor
final class WorkspaceBlankAndSimulationTests: XCTestCase {
    private func isolatedShell() -> (shell: WorkspaceShellModel, defaults: UserDefaults, suite: String) {
        let suite = "CircuitMakerTests.blank.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (WorkspaceShellModel(defaults: defaults), defaults, suite)
    }

    private func definition(name: String, script: String = "", spice: SpiceBinding? = nil,
                            id: String = UUID().uuidString) -> ComponentDefinition {
        ComponentDefinition(
            id: id, version: "1.0.0", name: name, author: "", source: "", license: "",
            pins: [ComponentPin(number: "1", name: "IN", electrical: "input",
                                symbol: GraphicPoint(x: 0, y: 0), angle: 0, length: 2.54,
                                breadboard: GraphicPoint(x: 0, y: 0)),
                   ComponentPin(number: "2", name: "OUT", electrical: "output",
                                symbol: GraphicPoint(x: 5, y: 0), angle: 0, length: 2.54,
                                breadboard: GraphicPoint(x: 5, y: 0))],
            graphics: [], pads: [], script: script, spice: spice
        )
    }

    // MARK: Blank projects

    func testWorkspaceStartsWithBlankProjectAndWelcomePage() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        XCTAssertTrue(model.showingWelcome)
        XCTAssertEqual(model.name, "Untitled")
        XCTAssertEqual(model.selectedFile, BlankProject.fileName)
        XCTAssertEqual(model.files, [BlankProject.fileName: ""])
        XCTAssertTrue(model.circuit.parts.isEmpty)
        XCTAssertTrue(model.circuit.wires.isEmpty)
        XCTAssertFalse(model.hasUnsavedChanges)
        XCTAssertFalse(model.canSimulate)
        XCTAssertEqual(model.simulationEligibility, .empty)
        XCTAssertEqual(shell.openDocuments, [.project])
        XCTAssertEqual(shell.workspace, .design)
    }

    func testNewBlankProjectIsEmptyAndRemovesSimulationNavigation() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        model.newBlank()
        XCTAssertFalse(model.showingWelcome)
        XCTAssertTrue(model.circuit.parts.isEmpty)
        XCTAssertEqual(model.files, [BlankProject.fileName: ""])
        XCTAssertEqual(model.hasUnsavedChanges, false)

        // Templates remain available and keep simulation navigation for supported circuits.
        model.new(.blink)
        XCTAssertFalse(model.showingWelcome)
        XCTAssertFalse(model.circuit.parts.isEmpty)
        XCTAssertTrue(model.canSimulate)
        model.openDocument(.simulation)
        XCTAssertEqual(shell.workspace, .simulation)
        XCTAssertTrue(shell.isDocumentOpen(.simulation))

        // Creating a blank project clears the circuit, sketch, and simulation tab.
        model.newBlank()
        XCTAssertTrue(model.circuit.parts.isEmpty)
        XCTAssertTrue(model.files.values.allSatisfy(\.isEmpty))
        XCTAssertFalse(model.canSimulate)
        XCTAssertFalse(shell.isDocumentOpen(.simulation))
        XCTAssertNotEqual(shell.workspace, .simulation)
        XCTAssertFalse(model.hasUnsavedChanges)
    }

    func testNewBlankProjectRemovesSimulationFromPersistedShell() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        shell.selectWorkspace(.simulation)
        shell.updateLayout { $0.bottomTab = BottomPanelTab.waveforms.rawValue }
        let model = Workspace(shell: shell)

        XCTAssertEqual(shell.workspace, .design)
        XCTAssertFalse(shell.isDocumentOpen(.simulation))
        XCTAssertFalse(model.canSimulate)
        XCTAssertEqual(model.activeBottomTab, .build)
        XCTAssertFalse(model.supportedBottomTabs().contains(.waveforms))
        XCTAssertFalse(model.supportedBottomTabs().contains(.simulation))
        XCTAssertFalse(model.supportedBottomTabs().contains(.serial))
    }

    func testOpeningSketchWithoutMetadataStartsWithEmptyCircuit() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CircuitMakerTests-\(UUID().uuidString)", isDirectory: true)
        let project = root.appendingPathComponent("SketchFixture", isDirectory: true)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try "void setup() {}\nvoid loop() {}\n".write(
            to: project.appendingPathComponent("SketchFixture.ino"), atomically: true, encoding: .utf8)

        let model = Workspace(shell: shell)
        model.openProject(at: project)
        XCTAssertFalse(model.showingWelcome)
        XCTAssertEqual(model.name, "SketchFixture")
        XCTAssertEqual(model.files["SketchFixture.ino"], "void setup() {}\nvoid loop() {}\n")
        XCTAssertTrue(model.circuit.parts.isEmpty)
        XCTAssertFalse(model.canSimulate)
        XCTAssertFalse(model.hasUnsavedChanges)

        XCTAssertEqual(shell.recentProjects.first?.name, "SketchFixture")
        XCTAssertEqual(shell.recentProjects.first?.path, project.standardizedFileURL.path)
        let reloaded = WorkspaceShellModel(defaults: defaults)
        XCTAssertEqual(reloaded.recentProjects.first?.path, project.standardizedFileURL.path)
    }

    func testWelcomeTransitionsAndRecentProjectRemoval() throws {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        model.openWorkspace(.design)
        XCTAssertFalse(model.showingWelcome)
        model.showWelcome()
        XCTAssertTrue(model.showingWelcome)

        model.new(.blink)
        XCTAssertFalse(model.showingWelcome)
        model.showWelcome()
        XCTAssertTrue(model.showingWelcome)

        let missing = URL(fileURLWithPath: "/tmp/CircuitMakerTests-missing-\(UUID().uuidString)")
        shell.recordRecentProject(missing, name: "Missing")
        let recent = try XCTUnwrap(shell.recentProjects.first)
        model.openRecent(recent)
        XCTAssertTrue(model.showingWelcome)
        XCTAssertTrue(shell.recentProjects.allSatisfy { $0.path != recent.path })
        XCTAssertNotNil(model.error)
        model.error = nil
    }

    // MARK: Simulation eligibility

    func testSimulationEligibilityForBuiltInAndCustomComponents() {
        XCTAssertEqual(Circuit().simulationEligibility, .empty)
        XCTAssertFalse(Circuit().canSimulate)

        let bareBoard = Circuit(parts: [Part(.breadboard, x: 0, y: 0)], wires: [])
        XCTAssertEqual(bareBoard.simulationEligibility, .empty, "A breadboard alone is not simulatable")

        let resistor = Circuit(parts: [Part(.resistor, x: 0, y: 0)], wires: [])
        XCTAssertEqual(resistor.simulationEligibility, .available)
        XCTAssertTrue(resistor.canSimulate)

        let missingDefinition = Part(.custom, x: 0, y: 0)
        let unsupported = Circuit(parts: [missingDefinition], wires: [])
        XCTAssertEqual(unsupported.simulationEligibility, .unsupported(["Custom component"]))

        let emptyScript = definition(name: "Imported IC", script: "   \n")
        var emptyPart = Part(.custom, x: 0, y: 0)
        emptyPart.definition = emptyScript
        let unsupportedCustom = Circuit(parts: [emptyPart], wires: [])
        XCTAssertEqual(unsupportedCustom.simulationEligibility, .unsupported(["Imported IC"]))

        let scripted = definition(name: "Sensor", script: "function onEvent() {}")
        var scriptedPart = Part(.custom, x: 0, y: 0)
        scriptedPart.definition = scripted
        XCTAssertEqual(Circuit(parts: [scriptedPart], wires: []).simulationEligibility, .available)

        let binding = SpiceBinding(source: "* test", subcircuit: "OPAMP", terminals: ["1": "1", "2": "2"])
        let spice = definition(name: "SPICE Part", spice: binding)
        var spicePart = Part(.custom, x: 0, y: 0)
        spicePart.definition = spice
        XCTAssertEqual(Circuit(parts: [spicePart], wires: []).simulationEligibility, .available)
    }

    func testSimulationNavigationAndActionsAreGatedUntilCircuitCanSimulate() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = Workspace(shell: shell)

        XCTAssertFalse(model.canSimulate)
        model.openWorkspace(.simulation)
        XCTAssertEqual(shell.workspace, .design)
        XCTAssertEqual(shell.openDocuments, [.project])
        XCTAssertEqual(model.error, model.simulationUnavailableReason)

        model.error = nil
        model.openDocument(.simulation)
        XCTAssertEqual(shell.workspace, .design)
        XCTAssertFalse(shell.isDocumentOpen(.simulation))
        XCTAssertEqual(model.error, model.simulationUnavailableReason)

        model.error = nil
        model.showBottomTab(.simulation)
        XCTAssertEqual(shell.layout().bottomTab, "")
        XCTAssertEqual(model.activeBottomTab, .build)
        XCTAssertEqual(model.error, model.simulationUnavailableReason)

        model.error = nil
        model.run()
        XCTAssertEqual(model.state, "Stopped")
        XCTAssertEqual(model.error, model.simulationUnavailableReason)
        XCTAssertTrue(model.output.contains(model.simulationUnavailableReason))
        XCTAssertFalse(buildCommands(model: model).contains { $0.id == "sim.run" })
        XCTAssertFalse(buildCommands(model: model).contains { $0.id == "workspace.simulation" })

        // Adding a supported part enables simulation navigation and commands.
        model.add(.resistor)
        XCTAssertTrue(model.canSimulate)
        XCTAssertEqual(model.simulationEligibility, .available)
        XCTAssertTrue(model.supportedBottomTabs().contains(.waveforms))
        XCTAssertTrue(model.supportedBottomTabs().contains(.simulation))
        XCTAssertTrue(buildCommands(model: model).contains { $0.id == "sim.run" })
        XCTAssertTrue(buildCommands(model: model).contains { $0.id == "workspace.simulation" })
        model.openDocument(.simulation)
        XCTAssertEqual(shell.workspace, .simulation)
        XCTAssertTrue(shell.isDocumentOpen(.simulation))
        XCTAssertFalse(model.showingWelcome)

        // Adding an unsupported custom part removes the workspace and tab again.
        model.addCustom(definition(name: "Imported IC", script: "  "))
        XCTAssertFalse(model.canSimulate)
        XCTAssertEqual(model.simulationEligibility, .unsupported(["Imported IC"]))
        XCTAssertNotEqual(shell.workspace, .simulation)
        XCTAssertFalse(shell.isDocumentOpen(.simulation))
        XCTAssertTrue(model.simulationUnavailableReason.contains("Imported IC"))

        // Removing the unsupported part re-enables simulation for the resistor.
        model.selection = model.circuit.parts.first { $0.kind == .custom }?.id
        model.deleteSelection()
        XCTAssertTrue(model.canSimulate)
    }

    func testSimulationDocumentAndWorkspaceCommandsRespectEligibility() {
        let (shell, defaults, suite) = isolatedShell()
        defer { defaults.removePersistentDomain(forName: suite) }
        shell.selectWorkspace(.simulation)
        let model = Workspace(shell: shell)
        XCTAssertFalse(model.canSimulate)
        XCTAssertEqual(shell.workspace, .design)

        model.new(.button)
        XCTAssertTrue(model.canSimulate)
        model.openWorkspace(.simulation)
        XCTAssertEqual(shell.workspace, .simulation)

        // A different example replaces the circuit and remains simulatable.
        model.new(.pot)
        XCTAssertTrue(model.canSimulate)
        XCTAssertTrue(buildCommands(model: model).contains { $0.category == "Simulation" })
    }

    // MARK: Navigation cleanup

    func testDesignBrowserSectionsNoLongerDuplicateWorkspaceNavigation() {
        let sections = DesignBrowserSection.allCases
        XCTAssertFalse(sections.map(\.rawValue).contains("electronics"))
        XCTAssertTrue(sections.contains(.simulation))
        XCTAssertTrue(DesignBrowserSection.defaultExpanded.contains(.project))
    }
}
