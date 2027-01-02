import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ECADCore

@MainActor final class Workspace: ObservableObject {
    @Published var name = "Untitled"
    @Published var folder: URL?
    @Published var files: [String: String] = BlankProject.files
    @Published var selectedFile = BlankProject.fileName
    @Published var circuit = BlankProject.circuit {
        didSet { simulationAvailabilityChanged() }
    }
    @Published var showingWelcome = true
    @Published var selection: String?
    @Published var pendingPin: String?
    @Published var mode = "Select" {
        didSet {
            if mode != "Wire" { pendingPin = nil; reconnect = nil }
        }
    }
    @Published var wireColor = "orange"
    @Published var reconnect: WireReconnect?
    @Published var layout = "Split"
    @Published var zoom = 1.0
    @Published var pan = CGSize.zero
    @Published var fitRequest = 0
    @Published var snapToGrid = true
    @Published var canvasSize = CGSize(width: 600, height: 400)
    @Published var output = "Ready. Install the Arduino toolchain in Settings to compile.\n"
    @Published var serial = ""
    @Published var warnings: [String] = []
    @Published var levels: [String: Double] = [:]
    @Published var state = "Stopped"
    @Published var stale = false
    @Published var diagnosticLine: Int?
    @Published var installing = false
    @Published var installUpdate: InstallUpdate?
    @Published var installLog = ""
    @Published var toolStatus = Toolchain.installed ? "Arduino Uno toolchain ready" : "Toolchain not installed"
    @Published var error: String?
    @Published var canUndo = false
    @Published var canRedo = false
    let library = ComponentLibrary()
    let ecad = try! ECADProjectStore()
    let shell: WorkspaceShellModel
    let schematic = SchematicEditorState()
    let pcb = ECADPCBSession()
    let board3D = Board3DState()
    let detachedWindows = DetachedWindowManager()
    @Published var customComponents: [ComponentDefinition] = []
    @Published private(set) var localLibraryRevision = 0
    @Published private(set) var lastViewedLibraryRevision = 0
    @Published var builder: ComponentDefinition?
    @Published var showingBuilder = false
    @Published var schematicView = false
    @Published var pcbMode = false
    @Published var simulationLog: [String] = []
    @Published var manufacturingStatus = ""
    @Published var waveformHistory: [[String: Double]] = []
    @Published var simulationProbeVisible = false
    @Published var showingSyncReview = false
    @Published private(set) var syncBaseline: ECADSyncBaseline?
    @Published private(set) var lastSyncConflicts: [ECADSyncConflict] = []
    private var past: [Circuit] = []
    private var future: [Circuit] = []
    private let worker = SimulationWorker()
    private let audio = BuzzerAudio()
    private var generation = UUID()
    private var loop: Task<Void, Never>?
    private var circuitDirty = true
    private var savedFiles: [String: String]?
    private var savedCircuit: Circuit?
    private var savedECAD = ECADDocument()
    private var installTask: Task<Void, Never>?
    private var installControl: InstallControl?
    private var installID: UUID?
    var soundEnabled = false
    init(shell: WorkspaceShellModel? = nil) {
        self.shell = shell ?? WorkspaceShellModel()
        customComponents = library.definitions
        if let document = try? ECADCatalog.importCircuit(circuit) { try? ecad.replaceDocument(document) }
        savedECAD = ecad.document
        savedFiles = files
        savedCircuit = circuit
        resetSyncBaseline()
        detachedWindows.attach(model: self)
        self.shell.reconcileSimulationAvailability(canSimulate: canSimulate)
        logSim("Project \(name) ready")
    }

    // MARK: Simulation eligibility

    var simulationEligibility: SimulationEligibility { circuit.simulationEligibility }
    var canSimulate: Bool { simulationEligibility.isAvailable }
    var simulationUnavailableReason: String { simulationEligibility.message }

    /// Stops a live run and removes Simulation navigation when the circuit no
    /// longer contains only components the simulator can run.
    private func simulationAvailabilityChanged() {
        let available = canSimulate
        shell.reconcileSimulationAvailability(canSimulate: available)
        if !available {
            simulationProbeVisible = false
            if state == "Running" || state == "Paused" || state == "Compiling" {
                stop()
            }
        }
    }

    /// Switches to a workspace through the single navigation path, respecting
    /// simulation eligibility and dismissing the welcome page.
    func openWorkspace(_ workspace: AppWorkspace) {
        guard workspace != .simulation || canSimulate else {
            error = simulationUnavailableReason
            return
        }
        showingWelcome = false
        switch workspace {
        case .schematic, .pcb: revealEditor(workspace)
        default: shell.selectWorkspace(workspace)
        }
    }

    /// Opens (or activates) a document tab, respecting simulation eligibility.
    func openDocument(_ document: DesignDocumentKind) {
        guard document != .simulation || canSimulate else {
            error = simulationUnavailableReason
            return
        }
        showingWelcome = false
        switch document.workspace {
        case .schematic, .pcb: revealEditor(document.workspace)
        default: shell.openDocument(document)
        }
    }

    /// Returns to the welcome page, prompting to save pending edits first.
    func showWelcome() {
        guard confirmLeaving() else { return }
        stop()
        showingWelcome = true
    }
    /// Resets editor presentation state after the document is replaced (new/open project).
    func resetEditors() {
        resetSyncBaseline()
        schematic.resetForNewDocument()
        pcb.cancelRoute()
        pcb.setSelection([], primary: nil, store: ecad)
        pcb.camera.center = nil
        pcb.camera.scale = nil
        pcb.status = "Ready"
        pcb.fitRequest += 1
        pcb.issueFilter = nil
        board3D.resetForDocument()
        simulationProbeVisible = false
        detachedWindows.syncTitles()
    }
    // MARK: Workspace-level commands

    var usesECADHistory: Bool {
        switch shell.workspace {
        case .schematic, .pcb, .board3D: return true
        case .design, .simulation, .library: return false
        }
    }
    var canUndoActive: Bool { usesECADHistory ? ecad.canUndo : canUndo }
    var canRedoActive: Bool { usesECADHistory ? ecad.canRedo : canRedo }
    var hasUnsavedChanges: Bool {
        let filesChanged = savedFiles.map { $0 != files } ?? (files != BlankProject.files)
        let circuitChanged = savedCircuit.map { $0 != circuit } ?? (circuit != BlankProject.circuit)
        return filesChanged || circuitChanged || savedECAD != ecad.document
    }
    func workspaceUndo() {
        if usesECADHistory { ecadUndo() } else { undo() }
    }
    func workspaceRedo() {
        if usesECADHistory { ecadRedo() } else { redo() }
    }
    func ecadUndo() {
        do {
            try ecad.undo()
            schematic.clearSelection()
            pcb.cancelRoute(); pcb.setSelection([], primary: nil, store: ecad)
            schematic.status = "Undo"
            pcb.status = "Undo"
        } catch { self.error = error.localizedDescription }
    }
    func ecadRedo() {
        do {
            try ecad.redo()
            schematic.clearSelection()
            pcb.cancelRoute(); pcb.setSelection([], primary: nil, store: ecad)
            schematic.status = "Redo"
            pcb.status = "Redo"
        } catch { self.error = error.localizedDescription }
    }
    func navigateSchematic(_ id: UUID) {
        schematic.navigate(id)
        ecad.select(nil, from: .schematic)
    }
    func logSim(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        simulationLog.append(formatter.string(from: Date()) + "  " + message)
        if simulationLog.count > 500 { simulationLog.removeFirst(simulationLog.count - 500) }
    }
    // MARK: Detached editors

    func detach(_ kind: DetachedEditorKind) {
        shell.setDetached(kind, true)
        detachedWindows.show(kind, model: self)
    }
    func attach(_ kind: DetachedEditorKind) {
        detachedWindows.close(kind)
        shell.setDetached(kind, false)
    }
    func toggleDetached(_ kind: DetachedEditorKind) {
        if shell.isDetached(kind) { attach(kind) } else { detach(kind) }
    }
    /// Brings the detached window forward if open, otherwise switches to the integrated workspace.
    func revealEditor(_ workspace: AppWorkspace) {
        guard workspace != .simulation || canSimulate else {
            error = simulationUnavailableReason
            return
        }
        showingWelcome = false
        if let kind = workspace.detachableEditor, shell.isDetached(kind) {
            detachedWindows.bringForward(kind)
        }
        shell.selectWorkspace(workspace)
    }
    // MARK: Schematic placement helpers

    func armSchematicPlacement(kind: PartKind? = nil, definition: ComponentDefinition? = nil) {
        showingWelcome = false
        schematic.pendingKind = kind
        schematic.pendingDefinition = definition
        schematic.tool = .place
        let name = kind?.title ?? definition?.name ?? ""
        schematic.status = "Click to place \(name)"
        shell.selectWorkspace(.schematic)
        if let editorKind = AppWorkspace.schematic.detachableEditor, shell.isDetached(editorKind) {
            detachedWindows.bringForward(editorKind)
        }
    }
    func placeSchematic(kind: PartKind?, definition: ComponentDefinition?, at point: ECADPoint) {
        do {
            var c: ECADComponent
            let document = ecad.document
            if let kind {
                let part = Part(kind, x: 0, y: 0)
                c = try ECADCatalog.component(part, designator: ECADCatalog.nextDesignator(kind, in: document), sheet: schematic.sheet)
            } else if let definition {
                c = try ECADComponentAdapter.component(from: definition,
                                                       designator: ECADCatalog.nextDesignator(.custom, in: document),
                                                       sheetID: schematic.sheet)
            } else { return }
            c.id = UUID(); c.schematicPosition = point
            try ecad.update { $0.components.append(c) }
            schematic.selectOnly(.component(c.id))
            ecad.select(.component(c.id), from: .schematic)
            schematic.status = "Placed " + c.designator
            schematic.pendingKind = nil; schematic.pendingDefinition = nil
        } catch { schematic.status = error.localizedDescription }
    }
    /// Handles a library drag payload (`kind.rawValue` or `custom:<hash>`) dropped on the schematic canvas.
    func handleSchematicDrop(_ payload: String, at point: ECADPoint) {
        if payload.hasPrefix("custom:") {
            let hash = String(payload.dropFirst(7))
            guard let def = customComponents.first(where: { $0.reference.hash == hash }) else {
                schematic.status = "Component package is not available in the local library."; return
            }
            placeSchematic(kind: nil, definition: def, at: point)
        } else if let kind = PartKind(rawValue: payload), kind != .custom {
            placeSchematic(kind: kind, definition: nil, at: point)
        }
    }
    // MARK: Schematic → PCB synchronization

    /// Pending logical changes between the last synchronized baseline and the current schematic.
    var syncPlan: ECADSyncPlan {
        guard let baseline = syncBaseline else { return ECADSyncPlan() }
        return ECADSyncEngine.plan(snapshot: ecad.snapshot, baseline: baseline)
    }
    func resetSyncBaseline() {
        syncBaseline = ECADSyncEngine.baseline(document: ecad.document, snapshot: ecad.snapshot)
        lastSyncConflicts = []
        showingSyncReview = false
    }
    /// Applies pending schematic changes to the board as one undoable update, preserving placement and routing.
    func applySyncToPCB() {
        guard let baseline = syncBaseline else { return }
        do {
            let application = try ECADSyncEngine.apply(snapshot: ecad.snapshot, baseline: baseline)
            if application.document != ecad.document {
                try ecad.update { $0 = application.document }
            }
            syncBaseline = application.baseline
            lastSyncConflicts = application.plan.conflicts
            let components = application.plan.componentChangeCount
            let nets = application.plan.netChangeCount
            var summary = "Updated PCB from schematic: \(components) component change\(components == 1 ? "" : "s"), \(nets) net change\(nets == 1 ? "" : "s")"
            if application.removedConnections > 0 {
                summary += ", \(application.removedConnections) stale connection\(application.removedConnections == 1 ? "" : "s") removed"
            }
            pcb.status = summary
            output += summary + "\n"
            logSim(summary)
            showingSyncReview = false
        } catch { self.error = error.localizedDescription }
    }

    // MARK: Cross-probing and navigation helpers

    /// Bottom panel tabs that apply to the active workspace and current circuit.
    func supportedBottomTabs(for workspace: AppWorkspace? = nil) -> [BottomPanelTab] {
        let workspace = workspace ?? shell.workspace
        return workspace.bottomTabs.filter { modelAllows(tab: $0) }
    }

    private func modelAllows(tab: BottomPanelTab) -> Bool {
        !tab.requiresSimulation || canSimulate
    }

    /// Resolves the visible bottom panel tab, falling back to a supported tab if
    /// the previously selected one is simulation-only and simulation is unavailable.
    var activeBottomTab: BottomPanelTab {
        let workspace = shell.workspace
        let resolved = shell.resolvedBottomTab(for: workspace)
        if modelAllows(tab: resolved), workspace.bottomTabs.contains(resolved) { return resolved }
        return supportedBottomTabs(for: workspace).first ?? .console
    }

    func showBottomTab(_ tab: BottomPanelTab) {
        if tab.requiresSimulation && !canSimulate {
            error = simulationUnavailableReason
            return
        }
        if !shell.workspace.bottomTabs.contains(tab) {
            switch tab {
            case .waveforms, .simulation: shell.selectWorkspace(.simulation)
            default: return
            }
        }
        shell.updateLayout { $0.bottomVisible = true; $0.bottomTab = tab.rawValue }
    }
    func showComponentInSchematic(_ id: UUID) {
        guard let c = ecad.components.first(where: { $0.id == id }) else { return }
        revealEditor(.schematic)
        schematic.sheet = c.sheetID
        schematic.selectOnly(.component(id))
        ecad.select(.component(id), from: .schematic)
        schematic.requestZoomToSelection()
    }
    func showComponentInPCB(_ id: UUID) {
        guard ecad.components.contains(where: { $0.id == id }) else { return }
        revealEditor(.pcb)
        pcb.cancelRoute()
        if let placement = ecad.document.placements[id] {
            pcb.setSelection([.component(id)], primary: .component(id), store: ecad)
            focusPCB(placement.position)
        } else {
            pcb.status = "\(ecad.components.first(where: { $0.id == id })?.designator ?? "Component") is not placed on the board yet."
        }
        ecad.select(.component(id), from: .pcb)
    }
    func editFootprint(_ id: UUID) {
        guard let c = ecad.components.first(where: { $0.id == id }) else { return }
        revealEditor(.schematic)
        schematic.selectOnly(.component(id))
        schematic.editingFootprintID = id
        schematic.status = "Editing footprint of \(c.designator)"
    }
    func openSourceFile(_ file: String) {
        guard files[file] != nil else { return }
        selectedFile = file
        showingWelcome = false
        shell.selectWorkspace(.design)
        if layout == "Circuit" { layout = "Split" }
    }
    func revealInFinder() {
        guard let folder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }
    func showLibraryDocument() {
        showingWelcome = false
        shell.openDocument(.library)
        markLibraryViewed()
    }

    // MARK: Local library change indicator

    /// True when the local component library changed since the Library tab was last viewed.
    var hasLocalLibraryChanges: Bool { localLibraryRevision > lastViewedLibraryRevision }

    func noteLocalLibraryChange() {
        localLibraryRevision += 1
    }

    func markLibraryViewed() {
        lastViewedLibraryRevision = localLibraryRevision
    }

    // MARK: Editor tools and review panels

    func setSchematicTool(_ tool: SchematicTool) {
        schematic.cancelPendingPlacement()
        schematic.tool = tool
        schematic.status = tool == .select ? "Ready" : schematicToolHint(tool)
    }

    func setPCBTool(_ tool: ECADPCBTool) {
        pcb.cancelRoute()
        pcb.tool = tool
        switch tool {
        case .select: pcb.status = "Ready"
        case .route: pcb.status = "Click a pad to start routing."
        case .pour: pcb.status = "Choose a net and draw a polygon. Double-click to finish."
        case .outline: pcb.status = "Draw a new board outline. Double-click to finish."
        case .via: pcb.status = "Click a copper trace to place a via."
        case .keepout: pcb.status = "Draw a keepout polygon on the active layer. Double-click to finish."
        case .dimension: pcb.status = "Click the start point of the dimension."
        case .place: pcb.status = "Click the board to place the component."
        }
    }

    func annotateDesignators() {
        do {
            try ECADActions.annotate(store: ecad)
            schematic.status = "Designators annotated"
            output += "Annotated schematic designators.\n"
        } catch {
            schematic.status = error.localizedDescription
        }
    }

    func showERC() {
        openWorkspace(.schematic)
        showBottomTab(.erc)
        let count = ECADERC.check(ecad.snapshot).count
        schematic.status = count == 0 ? "ERC clean" : "ERC: \(count) issue\(count == 1 ? "" : "s")"
    }

    func showDRC() {
        if shell.workspace != .pcb { openWorkspace(.pcb) }
        showBottomTab(.drc)
        pcb.changed(ecad)
        pcb.status = pcb.issues.isEmpty ? "Design rules clean" : "DRC: \(pcb.issues.count) issue\(pcb.issues.count == 1 ? "" : "s")"
    }

    // MARK: Manufacturing exports (shared by browser, ribbon, and panels)

    func exportManufacturingFiles(fabrication: Bool) {
        let snapshot = ecad.snapshot
        if fabrication && ECADManufacturingExport.needsFabricationWarning(snapshot) {
            let alert = NSAlert()
            alert.messageText = "Review manufacturing output"
            alert.informativeText = ECADManufacturingExport.warningMessage(snapshot)
            alert.addButton(withTitle: "Export review files")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        manufacturingStatus = "Preparing \(fabrication ? "fabrication" : "BOM") export…"
        Task {
            let result = await ECADManufacturingExport.promptAndRun(fabrication: fabrication, snapshot: snapshot)
            if let result {
                manufacturingStatus = result
                logSim(result)
            } else if manufacturingStatus.hasPrefix("Preparing") {
                manufacturingStatus = ""
            }
        }
    }

    func exportBoardModel(_ ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CircuitMaker-board.\(ext)"
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        manufacturingStatus = "Exporting \(ext.uppercased())…"
        do {
            try ECADManufacturingExport.exportModel(ext, snapshot: ecad.snapshot, folder: folder, to: url)
            manufacturingStatus = "Exported \(url.lastPathComponent)."
            logSim("Exported 3D model \(url.lastPathComponent)")
        } catch {
            manufacturingStatus = "3D export failed: " + error.localizedDescription
        }
    }

    /// Prompts for a single line of text. Returns nil when cancelled.
    func promptText(title: String, message: String = "", initial: String = "") -> String? {
        let alert = NSAlert()
        alert.messageText = title
        if !message.isEmpty { alert.informativeText = message }
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    func renameSheet(_ id: UUID) {
        guard let sheet = ecad.document.sheets.first(where: { $0.id == id }) else { return }
        guard let name = promptText(title: "Rename sheet", message: "Sheet names must be unique among sibling sheets.", initial: sheet.name),
              !name.isEmpty, name != sheet.name else { return }
        let siblings = ecad.document.sheets.filter { $0.parentID == sheet.parentID && $0.id != id }
        guard !siblings.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            self.error = "A sibling sheet already uses the name “\(name)”."; return
        }
        do {
            try ecad.update { d in
                guard let i = d.sheets.firstIndex(where: { $0.id == id }) else { return }
                d.sheets[i].name = name
            }
            schematic.status = "Renamed sheet to \(name)"
        } catch { self.error = error.localizedDescription }
    }
    func deleteSheet(_ id: UUID) {
        guard id != ECADSheet.rootID, let sheet = ecad.document.sheets.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete sheet “\(sheet.name)”?"
        alert.informativeText = "Child sheets, components, and wiring on this sheet will be removed."
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try ECADActions.removeSheet(id, store: ecad)
            if !ecad.document.sheets.contains(where: { $0.id == schematic.sheet }) {
                schematic.sheet = ECADSheet.rootID
            }
            schematic.status = "Deleted sheet \(sheet.name)"
        } catch { self.error = error.localizedDescription }
    }

    // MARK: PCB helpers

    func beginPCBPlacement(_ id: UUID) {
        guard let c = ecad.components.first(where: { $0.id == id }) else { return }
        pcb.cancelRoute()
        pcb.placing = id
        pcb.tool = .place
        pcb.setSelection([.component(id)], primary: .component(id), store: ecad)
        pcb.status = "Click the board to place " + c.designator
    }
    func selectNet(_ name: String) {
        if ecad.probe?.target == .net(name) {
            pcb.selection = nil; pcb.multiSelection = []
            ecad.select(nil, from: .pcb)
            pcb.status = "Ready"
        } else {
            pcb.selection = nil; pcb.multiSelection = []
            ecad.select(.net(name), from: .pcb)
            let rule = ecad.snapshot.netRules[name] ?? ECADRules.rule(for: name, board: ecad.document.board)
            let count = ecad.nets[name]?.pins.count ?? 0
            pcb.status = "Net \(name) · class \(rule.className) · clearance \(String(format: "%.2f", rule.clearance)) mm · \(count) pin\(count == 1 ? "" : "s")"
        }
    }
    func focusPCB(_ point: ECADPoint) {
        pcb.focusPoint = point
        pcb.focusRequest += 1
    }
    func preparePCB() {
        var pcb = circuit.pcb ?? PCBLayout()
        pcb.synchronize(circuit)
        if circuit.pcb != pcb { change { $0.pcb = pcb } }
    }
    func checkSchematic() {
        let issues = SchematicChecks.check(circuit)
        let alert = NSAlert()
        alert.messageText = "Schematic electrical checks"
        alert.informativeText = issues.isEmpty ? "No issues found by the current checks." : issues.joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        output += "Schematic check: " + (issues.isEmpty ? "no issues." : "\n" + issues.joined(separator: "\n")) + "\n"
        alert.runModal()
    }
    func addCustom(_ definition: ComponentDefinition, at point: CGPoint? = nil) {
        let center = point ?? CGPoint(x: (canvasSize.width / 2 - pan.width) / zoom,
                                      y: (canvasSize.height / 2 - pan.height) / zoom)
        var part = Part(.custom, x: center.x, y: center.y)
        part.component = definition.reference
        part.definition = definition
        change {
            $0.parts.append(part)
            CircuitPlacement.place(part.id, at: center, in: &$0, grid: snapToGrid)
        }
        selection = part.id; mode = "Select"
    }
    func editComponent(_ definition: ComponentDefinition? = nil) {
        showingWelcome = false
        if let definition { builder = definition }
        else {
            builder = ComponentDefinition(id: UUID().uuidString, version: "1.0.0", name: "New component",
                author: "", source: "", license: "",
                pins: [ComponentPin(number: "1", name: "IN", electrical: "input",
                    symbol: GraphicPoint(x: -5, y: 0), angle: 0, length: 2.54,
                    breadboard: GraphicPoint(x: 0, y: 0))],
                graphics: [SymbolGraphic(type: "rect",
                    points: [GraphicPoint(x: -2.5, y: -3), GraphicPoint(x: 2.5, y: 3)])],
                pads: [], script: "", spice: nil)
        }
        showingBuilder = true
    }
    func publishComponent(_ definition: ComponentDefinition) throws {
        let previous = customComponents
        try library.publish(definition)
        customComponents = library.definitions
        if customComponents != previous { noteLocalLibraryChange() }
        output += "Published \(definition.name) \(definition.version).\n"
    }
    func importCAD() -> ComponentDefinition? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Choose a KiCad symbol library or SnapEDA ZIP export."
        guard panel.runModal() == .OK else { return nil }
        do {
            let defs = try KiCadImporter.importFiles(panel.urls)
            guard !defs.isEmpty else { return nil }
            if defs.count == 1 { return defs[0] }
            let alert = NSAlert()
            alert.messageText = "Choose a symbol"
            let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
            popup.addItems(withTitles: defs.map(\.name))
            alert.accessoryView = popup
            alert.addButton(withTitle: "Import"); alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            return defs[popup.indexOfSelectedItem]
        } catch { self.error = error.localizedDescription; return nil }
    }
    func importComponentPackage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.data]
        panel.message = "Choose a CircuitMaker component package."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let previous = customComponents
            _ = try library.importPackage(url)
            customComponents = library.definitions
            if customComponents != previous { noteLocalLibraryChange() }
        } catch { self.error = error.localizedDescription }
    }
    func exportComponent(_ definition: ComponentDefinition) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(definition.name)-\(definition.version).circuitmakercomponent"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.export(definition, to: url) }
        catch { self.error = error.localizedDescription }
    }
    private func resolveComponents(_ circuit: inout Circuit) throws {
        for i in circuit.parts.indices where circuit.parts[i].kind == .custom {
            guard let ref = circuit.parts[i].component else {
                throw ComponentError.invalid("A custom component is missing its package reference.")
            }
            while library.resolve(ref) == nil {
                let alert = NSAlert()
                alert.messageText = "Component package required"
                alert.informativeText = "Import \(ref.name ?? ref.id), version \(ref.version), with hash \(ref.hash)."
                alert.addButton(withTitle: "Import Package…"); alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else {
                    throw ComponentError.invalid("Project opening cancelled because a component package is missing.")
                }
                let panel = NSOpenPanel()
                guard panel.runModal() == .OK, let url = panel.url else {
                    throw ComponentError.invalid("Project opening cancelled.")
                }
                let previous = customComponents
                _ = try library.importPackage(url)
                customComponents = library.definitions
                if customComponents != previous { noteLocalLibraryChange() }
            }
            circuit.parts[i].definition = library.resolve(ref)
        }
    }

    func change(_ action: (inout Circuit) -> Void) {
        let before = circuit
        action(&circuit)
        let refs = circuit.designators
        for i in circuit.parts.indices where circuit.parts[i].reference == nil {
            circuit.parts[i].reference = refs[circuit.parts[i].id]
        }
        guard before != circuit else { return }
        past.append(before); if past.count > 100 { past.removeFirst() }
        future.removeAll(); historyChanged()
    }
    private func historyChanged() {
        canUndo = !past.isEmpty; canRedo = !future.isEmpty; circuitDirty = true
    }
    func undo() {
        guard let previous = past.popLast() else { return }
        future.append(circuit); circuit = previous; selection = nil; pendingPin = nil; historyChanged()
    }
    func redo() {
        guard let next = future.popLast() else { return }
        past.append(circuit); circuit = next; selection = nil; pendingPin = nil; historyChanged()
    }
    func add(_ kind: PartKind, at point: CGPoint? = nil) {
        if kind == .uno && circuit.parts.contains(where: { $0.kind == .uno }) {
            error = "A project supports one Arduino Uno."; return
        }
        let center = CGPoint(x: (canvasSize.width / 2 - pan.width) / zoom,
                             y: (canvasSize.height / 2 - pan.height) / zoom)
        var location = point ?? center
        if point == nil {
            for offset in 0..<20 {
                let candidate = CGPoint(x: center.x + CGFloat(offset % 4) * 30, y: center.y + CGFloat(offset / 4) * 30)
                if !circuit.parts.contains(where: { hypot($0.x - candidate.x, $0.y - candidate.y) < 65 }) {
                    location = candidate; break
                }
            }
        }
        let part = Part(kind, x: location.x, y: location.y)
        change {
            $0.parts.append(part)
            CircuitPlacement.place(part.id, at: location, in: &$0, grid: snapToGrid)
        }
        selection = part.id; mode = "Select"
    }
    func movePart(_ id: String, to point: CGPoint) {
        change { CircuitPlacement.place(id, at: point, in: &$0, grid: snapToGrid) }
    }
    func zoomCanvas(to value: Double, anchor: CGPoint? = nil) {
        let next = min(2.5, max(0.2, value))
        let center = anchor ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let ratio = next / zoom
        pan = CGSize(width: center.x - (center.x - pan.width) * ratio,
                     height: center.y - (center.y - pan.height) * ratio)
        zoom = next
    }
    func pin(_ endpoint: String) {
        if mode == "Select" { mode = "Wire" }
        guard mode == "Wire" else { return }
        if let reconnect {
            change { doc in
                guard let i = doc.wires.firstIndex(where: { $0.id == reconnect.id }) else { return }
                let other = reconnect.start ? doc.wires[i].to : doc.wires[i].from
                guard endpoint != other else { return }
                if reconnect.start { doc.wires[i].from = endpoint } else { doc.wires[i].to = endpoint }
                doc.wires[i].waypoints = nil
            }
            selection = reconnect.id
            self.reconnect = nil; mode = "Select"
            return
        }
        guard let first = pendingPin else { pendingPin = endpoint; return }
        defer { pendingPin = nil }
        guard first != endpoint else { return }
        if circuit.wires.contains(where: { ($0.from == first && $0.to == endpoint) || ($0.to == first && $0.from == endpoint) }) { return }
        change { $0.wires.append(Wire(from: first, to: endpoint, color: wireColor)) }
    }
    func cancelWire() {
        pendingPin = nil; reconnect = nil; mode = "Select"
    }
    func reconnectWire(_ id: String, start: Bool) {
        guard let wire = circuit.wires.first(where: { $0.id == id }) else { return }
        mode = "Wire"; reconnect = WireReconnect(id: id, start: start)
        pendingPin = start ? wire.to : wire.from
    }
    func endpointTitle(_ endpoint: String) -> String {
        let fields = endpoint.split(separator: ":").map(String.init)
        guard fields.count >= 2, let part = circuit.parts.first(where: { $0.id == fields[0] }) else { return endpoint }
        if fields.count == 3 { return "\(part.kind.title) · \(fields[2])" }
        return "\(part.kind.title) · \(fields[1])"
    }
    func updateWireColor(_ id: String, color: String) {
        change { doc in if let i = doc.wires.firstIndex(where: { $0.id == id }) { doc.wires[i].color = color } }
    }
    func autoRoute(_ id: String) {
        change { doc in if let i = doc.wires.firstIndex(where: { $0.id == id }) { doc.wires[i].waypoints = nil } }
    }
    func deleteSelection() {
        guard let id = selection else { return }
        change { doc in
            doc.parts.removeAll { $0.id == id }
            doc.wires.removeAll { $0.id == id || $0.from.hasPrefix(id + ":") || $0.to.hasPrefix(id + ":") }
            doc.netLabels?.removeAll { $0.endpoint.hasPrefix(id + ":") }
        }
        selection = nil
    }
    func nameNet(_ endpoint: String) {
        let alert = NSAlert()
        alert.messageText = "Name connection"
        alert.informativeText = "Labels with the same name connect electrically."
        let existing = circuit.netLabels?.first(where: { $0.endpoint == endpoint })
        let field = NSTextField(string: existing?.name ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 220, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard name.isEmpty || name.range(of: #"^[A-Z_][A-Z0-9_]{0,31}$"#, options: .regularExpression) != nil else {
            error = "Use up to 32 letters, numbers or underscores, starting with a letter or underscore."; return
        }
        change { doc in
            var labels = doc.netLabels ?? []
            labels.removeAll { $0.endpoint == endpoint }
            if !name.isEmpty { labels.append(NetLabel(endpoint: endpoint, name: name)) }
            doc.netLabels = labels
        }
    }
    func duplicateSelection() {
        guard let original = circuit.parts.first(where: { $0.id == selection }), original.kind != .uno else { return }
        var copy = original
        copy.id = UUID().uuidString; copy.reference = nil
        copy.x += 40; copy.y += 40; copy.pressed = false
        change { $0.parts.append(copy) }
        selection = copy.id
    }
    func renameReference(_ id: String) {
        guard let current = circuit.designators[id] else { return }
        let alert = NSAlert()
        alert.messageText = "Component designator"
        let field = NSTextField(string: current)
        field.frame = NSRect(x: 0, y: 0, width: 180, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Save"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let ref = field.stringValue.uppercased().trimmingCharacters(in: .whitespaces)
        guard ref.range(of: #"^[A-Z]{1,4}[0-9]{1,5}$"#, options: .regularExpression) != nil,
              !circuit.designators.contains(where: { $0.key != id && $0.value == ref }) else {
            error = "Use a unique designator such as R1 or U2."; return
        }
        change { doc in
            if let i = doc.parts.firstIndex(where: { $0.id == id }) { doc.parts[i].reference = ref }
            if let i = doc.pcb?.footprints.firstIndex(where: { $0.id == id }) { doc.pcb?.footprints[i].reference = ref }
        }
    }
    func rotateSelection() {
        guard let id = selection else { return }
        change { doc in
            guard let i = doc.parts.firstIndex(where: { $0.id == id }) else { return }
            let center = doc.parts[i]
            doc.parts[i].rotation = (center.rotation + 90).truncatingRemainder(dividingBy: 360)
            if center.kind == .breadboard {
                let attached = Set(doc.wires.filter {
                    $0.color == "socket" && $0.to.hasPrefix(id + ":hole:")
                }.compactMap { $0.from.split(separator: ":").first.map(String.init) })
                for j in doc.parts.indices where attached.contains(doc.parts[j].id) {
                    let dx = doc.parts[j].x - center.x, dy = doc.parts[j].y - center.y
                    doc.parts[j].x = center.x - dy; doc.parts[j].y = center.y + dx
                    doc.parts[j].rotation = (doc.parts[j].rotation + 90).truncatingRemainder(dividingBy: 360)
                }
            } else {
                doc.wires.removeAll { $0.color == "socket" && $0.from.hasPrefix(id + ":") }
            }
        }
    }
    func interact(_ id: String, value: Double? = nil, pressed: Bool? = nil) {
        guard let i = circuit.parts.firstIndex(where: { $0.id == id }) else { return }
        if let value { circuit.parts[i].value = value }
        if let pressed { circuit.parts[i].pressed = pressed }
        circuitDirty = true
    }
    func codeChanged(_ text: String, file: String) {
        files[file] = text
        if state == "Running" || state == "Paused" || state == "Compiling" { stale = true }
    }
    func openDiagnostic(_ file: String, line: Int) {
        guard files[file] != nil else { return }
        selectedFile = file; diagnosticLine = line
        if layout == "Circuit" { layout = "Split" }
    }
    func new(_ example: Example) {
        guard confirmLeaving() else { return }
        stop(); name = example.rawValue.replacingOccurrences(of: " ", with: "_")
        folder = nil; selectedFile = name + ".ino"; files = [selectedFile: example.code]
        showingWelcome = false
        circuit = example.circuit
        resetECADFromCircuit()
        selection = nil; pendingPin = nil; past = []; future = []; historyChanged()
        output = "Created \(example.rawValue) project.\n"; serial = ""
        savedFiles = files; savedCircuit = circuit
        fitRequest += 1
        resetEditors()
        logSim("New project \(name) from \(example.rawValue)")
    }
    func newBlank() {
        guard confirmLeaving() else { return }
        stop()
        name = "Untitled"; folder = nil; selectedFile = BlankProject.fileName
        files = BlankProject.files
        showingWelcome = false
        circuit = BlankProject.circuit
        resetECADFromCircuit()
        selection = nil; pendingPin = nil; past = []; future = []; historyChanged()
        savedFiles = files; savedCircuit = circuit
        output = "Created a new project.\n"; serial = ""
        fitRequest += 1
        resetEditors()
        logSim("New blank project")
    }
    func newFile() {
        let alert = NSAlert()
        alert.messageText = "New source file"
        alert.informativeText = "Enter a .h, .cpp or .ino filename."
        let field = NSTextField(string: "helpers.h")
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field; alert.addButton(withTitle: "Create"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let filename = field.stringValue
        guard filename == URL(fileURLWithPath: filename).lastPathComponent,
              ["h","cpp","c","ino","hpp"].contains(URL(fileURLWithPath: filename).pathExtension),
              files[filename] == nil else { error = "Choose a unique source filename."; return }
        files[filename] = ""; selectedFile = filename
        showingWelcome = false
        shell.selectWorkspace(.design)
    }
    func open() {
        guard confirmLeaving() else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openProject(at: url)
    }
    /// Opens a sketch folder. Sketch folders without CircuitMaker metadata start
    /// with an empty circuit rather than a preselected Arduino Uno.
    func openProject(at url: URL) {
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
            var source: [String: String] = [:]
            for file in names where ["ino","h","hpp","c","cpp"].contains(URL(fileURLWithPath: file).pathExtension) {
                source[file] = try String(contentsOf: url.appendingPathComponent(file), encoding: .utf8)
            }
            guard let main = source.keys.sorted().first(where: { $0 == url.lastPathComponent + ".ino" })
                    ?? source.keys.sorted().first(where: { $0.hasSuffix(".ino") }) else {
                throw ToolError.message("Select an Arduino sketch folder containing an .ino file.")
            }
            let metadata = url.appendingPathComponent(".circuitmaker/circuit.json")
            var doc = FileManager.default.fileExists(atPath: metadata.path)
                ? try JSONDecoder().decode(Circuit.self, from: Data(contentsOf: metadata))
                : Circuit()
            guard doc.version == 1 else { throw ToolError.message("Unsupported circuit format version.") }
            guard Set(doc.parts.map(\.id)).count == doc.parts.count,
                  Set(doc.wires.map(\.id)).count == doc.wires.count else {
                throw ToolError.message("The project contains duplicate component or wire IDs.")
            }
            try resolveComponents(&doc)
            let ecadFile = url.appendingPathComponent(".circuitmaker/ecad.json")
            let ecadDoc = FileManager.default.fileExists(atPath: ecadFile.path)
                ? try JSONDecoder().decode(ECADDocument.self, from: Data(contentsOf: ecadFile))
                : try ECADCatalog.importCircuit(doc)
            _ = try ECADResolver.resolve(ecadDoc)
            stop(); folder = url; name = url.lastPathComponent; files = source; selectedFile = main
            try ecad.replaceDocument(ecadDoc)
            circuit = doc; selection = nil; pendingPin = nil; past = []; future = []; historyChanged()
            output = "Opened \(name).\n"; serial = ""
            savedFiles = files; savedCircuit = circuit
            savedECAD = ecad.document
            showingWelcome = false
            shell.recordRecentProject(url, name: name)
            resetEditors()
            logSim("Opened \(name)")
        } catch { self.error = error.localizedDescription }
    }
    func openRecent(_ recent: RecentProject) {
        guard confirmLeaving() else { return }
        let url = URL(fileURLWithPath: recent.path, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else {
            shell.removeRecentProject(recent)
            error = "The project folder “\(recent.path)” is no longer available."
            return
        }
        openProject(at: url)
    }
    func save() {
        if folder == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            panel.message = "Choose a location and name for the sketch folder."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let newName = url.lastPathComponent.replacingOccurrences(of: " ", with: "_")
            let target = url.deletingLastPathComponent().appendingPathComponent(newName, isDirectory: true)
            guard !FileManager.default.fileExists(atPath: target.path) else { error = "A folder with that name already exists."; return }
            if let old = files.keys.first(where: { $0 == name + ".ino" }), let code = files.removeValue(forKey: old) {
                files[newName + ".ino"] = code
                if selectedFile == old { selectedFile = newName + ".ino" }
            }
            name = newName; folder = target
        }
        guard let folder else { return }
        do {
            try write(to: folder); output += "Saved \(name).\n"
            savedFiles = files; savedCircuit = circuit; savedECAD = ecad.document
            shell.recordRecentProject(folder, name: name)
        }
        catch { self.error = error.localizedDescription }
    }
    private func confirmLeaving() -> Bool {
        let changed = savedFiles.map { $0 != files } ?? (files != BlankProject.files)
        let circuitChanged = savedCircuit.map { $0 != circuit } ?? (circuit != BlankProject.circuit)
        guard changed || circuitChanged || savedECAD != ecad.document else { return true }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(name)?"
        alert.informativeText = "Your current project has unsaved changes."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            save()
            return savedFiles == files && savedCircuit == circuit && savedECAD == ecad.document
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }
    private func write(to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for (file, text) in files { try text.write(to: url.appendingPathComponent(file), atomically: true, encoding: .utf8) }
        let metadata = url.appendingPathComponent(".circuitmaker", isDirectory: true)
        try fm.createDirectory(at: metadata, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(circuit).write(to: metadata.appendingPathComponent("circuit.json"), options: .atomic)
        try encoder.encode(ecad.document).write(to: metadata.appendingPathComponent("ecad.json"), options: .atomic)
    }
    private func resetECADFromCircuit() {
        do { try ecad.replaceDocument(ECADCatalog.importCircuit(circuit)); savedECAD = ecad.document }
        catch { self.error = "Could not initialize the ECAD schematic: " + error.localizedDescription }
    }
    func importCurrentCircuitIntoECAD() {
        let alert = NSAlert()
        alert.messageText = "Replace the ECAD schematic?"
        alert.informativeText = "This replaces its sheets, placements, and routing with the current circuit."
        alert.addButton(withTitle: "Replace"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let imported = try ECADCatalog.importCircuit(circuit)
            try ecad.update { $0 = imported }
            resetSyncBaseline()
        } catch { self.error = error.localizedDescription }
    }
    func install(existingCLI: URL? = nil) {
        guard !installing else { return }
        let id = UUID(), control = InstallControl()
        installID = id; installControl = control; installing = true
        installLog = ""; installUpdate = InstallUpdate(stage: "Preparing", detail: "Starting installation")
        toolStatus = "Installing Arduino toolchain"
        installTask = Task { [self] in
            do {
                let log = try await Toolchain.install(existingCLI: existingCLI, control: control) { [weak self] update in
                    DispatchQueue.main.async {
                        guard let self, self.installID == id else { return }
                        self.installUpdate = update
                        self.toolStatus = update.stage
                        if let log = update.log {
                            self.installLog += log
                            if self.installLog.count > 100000 { self.installLog = String(self.installLog.suffix(80000)) }
                        }
                    }
                }
                guard installID == id else { return }
                toolStatus = "Arduino Uno toolchain ready"; output += log + "\n"
                installUpdate = InstallUpdate(stage: "Complete", detail: "Arduino Uno is ready", fraction: 1)
            } catch {
                guard installID == id else { return }
                if error is CancellationError || Task.isCancelled {
                    toolStatus = "Installation cancelled"
                    installUpdate = InstallUpdate(stage: "Cancelled", detail: "Retry to finish installing the toolchain")
                } else {
                    toolStatus = "Installation failed"
                    installUpdate = InstallUpdate(stage: "Failed", detail: error.localizedDescription)
                    installLog += "\n" + error.localizedDescription
                }
            }
            installID = nil; installControl = nil; installTask = nil; installing = false
        }
    }
    func cancelInstall() {
        guard installing else { return }
        installUpdate = InstallUpdate(stage: "Cancelling", detail: "Stopping installation")
        toolStatus = "Cancelling installation"
        installControl?.cancel(); installTask?.cancel()
    }
    func run() {
        stop()
        guard canSimulate else {
            error = simulationUnavailableReason
            output += simulationUnavailableReason + "\n"
            logSim("Simulation unavailable: \(simulationUnavailableReason)")
            return
        }
        guard Toolchain.installed else { error = "Install the Arduino toolchain in Settings first."; return }
        let token = UUID(); generation = token
        state = "Compiling"; stale = false; serial = ""; warnings = []; levels = [:]
        waveformHistory.removeAll()
        output += "Compiling \(name) for Arduino Uno…\n"
        logSim("Compiling \(name) for Arduino Uno…")
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let sketch = temp.appendingPathComponent(name, isDirectory: true)
        let snapshot = files, circuitSnapshot = circuit, projectName = name, sourceFolder = folder
        Task {
            do {
                defer { try? FileManager.default.removeItem(at: temp) }
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                if let sourceFolder {
                    try FileManager.default.copyItem(at: sourceFolder, to: sketch)
                } else {
                    try FileManager.default.createDirectory(at: sketch, withIntermediateDirectories: true)
                }
                for (file, text) in snapshot { try text.write(to: sketch.appendingPathComponent(file), atomically: true, encoding: .utf8) }
                let result = try await Task.detached { try Toolchain.compile(folder: temp, name: projectName) }.value
                guard generation == token else { return }
                output += result.1 + "\n"
                try await worker.start(hex: result.0, circuit: circuitSnapshot)
                guard generation == token else { return }
                state = "Running"; circuitDirty = true
                logSim("Simulation started · \(name) on Arduino Uno")
                startLoop(token)
            } catch {
                guard generation == token else { return }
                state = "Stopped"; output += error.localizedDescription + "\n"
                logSim("Build/simulation failed: \(error.localizedDescription)")
            }
        }
    }
    private func startLoop(_ token: UUID) {
        loop?.cancel()
        loop = Task {
            while !Task.isCancelled && generation == token && state == "Running" {
                let started = ProcessInfo.processInfo.systemUptime
                do {
                    let update = circuitDirty ? circuit : nil
                    circuitDirty = false
                    let frame = try await worker.step(circuit: update)
                    guard !Task.isCancelled, generation == token else { return }
                    levels = frame.brightness; warnings = frame.warnings
                    waveformHistory.append(frame.brightness)
                    if waveformHistory.count > 600 { waveformHistory.removeFirst(waveformHistory.count - 600) }
                    serial += frame.serial
                    if serial.count > 100000 { serial = String(serial.suffix(80000)) }
                    let sound = UserDefaults.standard.bool(forKey: "soundEnabled")
                    audio.set(sound ? (frame.tones.values.max() ?? 0) : 0)
                } catch {
                    output += error.localizedDescription + "\n"; logSim("Simulation error: \(error.localizedDescription)"); stop(); return
                }
                let remaining = 0.04 - (ProcessInfo.processInfo.systemUptime - started)
                if remaining > 0 { try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
            }
        }
    }
    func pause() {
        guard state == "Running" else { return }
        state = "Paused"; loop?.cancel(); audio.set(0)
        logSim("Simulation paused")
    }
    func resume() {
        guard state == "Paused" else { return }
        state = "Running"; startLoop(generation)
        logSim("Simulation resumed")
    }
    func stop() {
        let wasActive = state == "Running" || state == "Paused" || state == "Compiling"
        generation = UUID(); loop?.cancel(); loop = nil; worker.stop()
        state = "Stopped"; levels = [:]; warnings = []; stale = false; audio.set(0)
        waveformHistory.removeAll()
        if wasActive { logSim("Simulation stopped") }
    }
    func sendSerial(_ text: String) { worker.send(text + "\n") }
}
