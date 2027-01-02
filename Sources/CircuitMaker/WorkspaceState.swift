import Foundation
import SwiftUI
import Observation
import ECADCore

/// Camera state shared by every host of an editor canvas (integrated and detached).
/// It is deliberately outside observation so panning and zooming never trigger
/// SwiftUI updates; recreating a canvas simply restores this camera.
final class CanvasCamera {
    var center: ECADPoint?
    var scale: Double?
    var sheet: UUID?
}

enum AppWorkspace: String, CaseIterable, Identifiable, Codable {
    case design, schematic, pcb, board3D, simulation, library

    /// Workspaces reachable from the Workspace menu, ⌘1–⌘5, and command palette.
    /// Document tabs are the window's single navigation path.
    static let primaryWorkspaces: [AppWorkspace] = [.design, .schematic, .pcb, .board3D, .simulation]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .design: return "Electronics Design"
        case .schematic: return "Schematic"
        case .pcb: return "PCB Layout"
        case .board3D: return "3D PCB"
        case .simulation: return "Simulation"
        case .library: return "Library"
        }
    }

    var compactTitle: String {
        switch self {
        case .design: return "Electronics"
        case .schematic: return "Schematic"
        case .pcb: return "PCB"
        case .board3D: return "3D PCB"
        case .simulation: return "Simulation"
        case .library: return "Library"
        }
    }

    var icon: String {
        switch self {
        case .design: return "square.grid.2x2"
        case .schematic: return "point.3.connected.trianglepath.dotted"
        case .pcb: return "square.stack.3d.up"
        case .board3D: return "cube"
        case .simulation: return "waveform.path.ecg"
        case .library: return "books.vertical"
        }
    }

    var sidebarTabs: [SidebarTab] {
        switch self {
        case .design: return [.project, .library, .hierarchy]
        case .schematic: return [.project, .hierarchy, .library]
        case .pcb: return [.project, .layers, .objects]
        case .board3D: return [.project, .layers, .objects]
        case .simulation: return [.project, .hierarchy, .library]
        case .library: return [.library, .project]
        }
    }

    var defaultSidebarTab: SidebarTab { sidebarTabs[0] }

    var bottomTabs: [BottomPanelTab] {
        switch self {
        case .design: return [.build, .console, .simulation, .waveforms, .serial]
        case .schematic: return [.erc, .console, .simulation, .serial, .build]
        case .pcb: return [.drc, .manufacturing, .console, .simulation, .serial]
        case .board3D: return [.manufacturing, .drc, .console, .simulation, .serial]
        case .simulation: return [.simulation, .waveforms, .serial, .build, .console]
        case .library: return [.console, .build, .manufacturing, .simulation, .serial]
        }
    }

    var defaultBottomTab: BottomPanelTab { bottomTabs[0] }

    var detachableEditor: DetachedEditorKind? {
        switch self {
        case .schematic: return .schematic
        case .pcb: return .pcb
        default: return nil
        }
    }

    var documentKind: DesignDocumentKind { DesignDocumentKind(workspace: self) }
}

/// An openable editor document shown as a tab in the main window.
enum DesignDocumentKind: String, CaseIterable, Identifiable, Codable {
    case project, schematic, pcb, board3D, simulation, library

    var id: String { rawValue }

    init(workspace: AppWorkspace) {
        switch workspace {
        case .design: self = .project
        case .schematic: self = .schematic
        case .pcb: self = .pcb
        case .board3D: self = .board3D
        case .simulation: self = .simulation
        case .library: self = .library
        }
    }

    var workspace: AppWorkspace {
        switch self {
        case .project: return .design
        case .schematic: return .schematic
        case .pcb: return .pcb
        case .board3D: return .board3D
        case .simulation: return .simulation
        case .library: return .library
        }
    }

    var title: String { workspace.title }
    var compactTitle: String { workspace.compactTitle }
    var icon: String { workspace.icon }
}

/// Top-level groups in the hierarchical design browser. Workspace navigation lives
/// in the document tabs rather than being repeated as browser rows.
enum DesignBrowserSection: String, CaseIterable, Identifiable, Codable {
    case project, schematics, pcb, components, libraries, manufacturing, simulation, firmware

    static let defaultExpanded: Set<DesignBrowserSection> = [.project, .schematics]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .project: return "Project"
        case .schematics: return "Schematics"
        case .pcb: return "PCB Layouts"
        case .components: return "Components"
        case .libraries: return "Libraries"
        case .manufacturing: return "Manufacturing"
        case .simulation: return "Simulation"
        case .firmware: return "Firmware"
        }
    }
    var icon: String {
        switch self {
        case .project: return "folder"
        case .schematics: return "point.3.connected.trianglepath.dotted"
        case .pcb: return "square.stack.3d.up"
        case .components: return "square.on.square"
        case .libraries: return "books.vertical"
        case .manufacturing: return "shippingbox"
        case .simulation: return "waveform.path.ecg"
        case .firmware: return "chevron.left.forwardslash.chevron.right"
        }
    }
}

/// A project folder recorded for the welcome page. Stored by the shell model so
/// tests can isolate it with their own UserDefaults suite.
struct RecentProject: Codable, Identifiable, Equatable {
    var path: String
    var name: String
    var lastOpened: Date
    var id: String { path }
}

enum DetachedEditorKind: String, CaseIterable, Identifiable {
    case schematic, pcb
    var id: String { rawValue }
    var title: String { self == .schematic ? "Schematic" : "PCB Layout" }
    var icon: String { self == .schematic ? AppWorkspace.schematic.icon : AppWorkspace.pcb.icon }
}

enum PanelKind: String, CaseIterable, Identifiable {
    case left, right, bottom
    var id: String { rawValue }
    var title: String {
        switch self {
        case .left: return "Browser"
        case .right: return "Inspector"
        case .bottom: return "Output Panel"
        }
    }
    var icon: String {
        switch self {
        case .left: return "sidebar.left"
        case .right: return "sidebar.right"
        case .bottom: return "rectangle.bottomthird.inset.filled"
        }
    }
}

enum SidebarTab: String, CaseIterable, Identifiable {
    case project, hierarchy, library, layers, objects
    var id: String { rawValue }
    var title: String {
        switch self {
        case .project: return "Project"
        case .hierarchy: return "Design"
        case .library: return "Library"
        case .layers: return "Layers"
        case .objects: return "Objects"
        }
    }
    var icon: String {
        switch self {
        case .project: return "folder"
        case .hierarchy: return "list.bullet.indent"
        case .library: return "square.stack.3d.up"
        case .layers: return "square.3.layers.3d"
        case .objects: return "circle.hexagongrid"
        }
    }
}

enum BottomPanelTab: String, CaseIterable, Identifiable {
    case console, build, erc, drc, simulation, waveforms, serial, manufacturing
    var id: String { rawValue }
    /// Simulation output panels are unavailable until the circuit can simulate.
    var requiresSimulation: Bool {
        switch self {
        case .simulation, .waveforms, .serial: return true
        default: return false
        }
    }
    var title: String {
        switch self {
        case .console: return "Console"
        case .build: return "Build"
        case .erc: return "ERC"
        case .drc: return "DRC"
        case .simulation: return "Simulation"
        case .waveforms: return "Waveforms"
        case .serial: return "Serial"
        case .manufacturing: return "Manufacturing"
        }
    }
    var icon: String {
        switch self {
        case .console: return "terminal"
        case .build: return "hammer"
        case .erc: return "checkmark.shield"
        case .drc: return "exclamationmark.triangle"
        case .simulation: return "waveform.path.ecg"
        case .waveforms: return "chart.xyaxis.line"
        case .serial: return "cable.connector"
        case .manufacturing: return "shippingbox"
        }
    }
}

enum ToolbarSection: String, CaseIterable, Identifiable {
    case project, edit, simulation, workspace, commands, view
    var id: String { rawValue }
    var title: String {
        switch self {
        case .project: return "Project Controls"
        case .edit: return "Undo / Redo"
        case .simulation: return "Simulation Controls"
        case .workspace: return "Detached Editor"
        case .commands: return "Editor Commands"
        case .view: return "View & Display"
        }
    }
}

/// Persisted per-workspace panel geometry and tab selection.
struct PanelLayout: Codable, Equatable {
    static let leftWidthRange: ClosedRange<Double> = 190...360
    static let rightWidthRange: ClosedRange<Double> = 232...420
    static let bottomHeightRange: ClosedRange<Double> = 110...420

    var leftVisible = true
    var rightVisible = true
    var bottomVisible = true
    var leftWidth: Double = 250
    var rightWidth: Double = 294
    var bottomHeight: Double = 160
    var leftTab: String = SidebarTab.project.rawValue
    var bottomTab: String = ""
    var inspectorTab: String = ""

    /// `dx` is the horizontal drag delta of the divider. Positive moves the divider right.
    mutating func resizeLeft(by dx: Double) {
        leftWidth = min(Self.leftWidthRange.upperBound, max(Self.leftWidthRange.lowerBound, leftWidth + dx))
    }
    /// Positive `dx` moves the right divider right, shrinking the inspector.
    mutating func resizeRight(by dx: Double) {
        rightWidth = min(Self.rightWidthRange.upperBound, max(Self.rightWidthRange.lowerBound, rightWidth - dx))
    }
    /// `dy` is the vertical drag delta of the horizontal divider. Positive moves it down,
    /// growing the bottom panel.
    mutating func resizeBottom(by dy: Double) {
        bottomHeight = min(Self.bottomHeightRange.upperBound, max(Self.bottomHeightRange.lowerBound, bottomHeight + dy))
    }
}

@Observable @MainActor final class WorkspaceShellModel {
    var workspace: AppWorkspace = .design
    var layouts: [String: PanelLayout] = [:]
    var detached: Set<String> = []
    var visibleToolbarSections: Set<String> = Set(ToolbarSection.allCases.map(\.rawValue))
    var openDocuments: [DesignDocumentKind] = [.project]
    var ribbonVisible = true
    var expandedBrowserSections: Set<String> = Set(DesignBrowserSection.defaultExpanded.map(\.rawValue))
    var paletteVisible = false
    var toolbarCustomizerVisible = false
    var recentProjects: [RecentProject] = []

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let storageKey = "CircuitMaker.workspace.shell.v2"
    @ObservationIgnored private static let recentKey = "CircuitMaker.workspace.recent.v1"
    private static let recentLimit = 8

    private struct Persisted: Codable {
        var workspace: String
        var layouts: [String: PanelLayout]
        var toolbarSections: [String]
        var openDocuments: [String]?
        var ribbonVisible: Bool?
        var expandedBrowserSections: [String]?
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.recentKey),
           let recent = try? JSONDecoder().decode([RecentProject].self, from: data) {
            recentProjects = Array(recent.prefix(Self.recentLimit))
        }
        guard let data = defaults.data(forKey: Self.storageKey),
              let saved = try? JSONDecoder().decode(Persisted.self, from: data) else { return }
        let savedWorkspace = AppWorkspace(rawValue: saved.workspace) ?? .design
        workspace = savedWorkspace
        layouts = saved.layouts
        // An empty list is a valid persisted state (all sections hidden); the toolbar
        // shows a Reset Toolbar affordance in that case.
        let known = Set(ToolbarSection.allCases.map(\.rawValue))
        visibleToolbarSections = Set(saved.toolbarSections).intersection(known)
        if let rawDocuments = saved.openDocuments {
            var seen = Set<DesignDocumentKind>()
            var documents = rawDocuments
                .compactMap(DesignDocumentKind.init(rawValue:))
                .filter { $0 != .project && seen.insert($0).inserted }
            // The Project tab is pinned as the first tab.
            documents.insert(.project, at: 0)
            let active = savedWorkspace.documentKind
            if !documents.contains(active) { documents.append(active) }
            openDocuments = documents
        } else {
            let active = savedWorkspace.documentKind
            openDocuments = active == .project ? [.project] : [.project, active]
        }
        ribbonVisible = saved.ribbonVisible ?? true
        if let expanded = saved.expandedBrowserSections {
            let knownSections = Set(DesignBrowserSection.allCases.map(\.rawValue))
            expandedBrowserSections = Set(expanded).intersection(knownSections)
        }
    }

    /// The Library document has its own list/detail panes, so the browser,
    /// inspector and output panels start hidden there; toggling them still
    /// persists as usual.
    static func defaultLayout(for workspace: AppWorkspace) -> PanelLayout {
        var layout = PanelLayout()
        if workspace == .library {
            layout.leftVisible = false
            layout.rightVisible = false
            layout.bottomVisible = false
        }
        return layout
    }

    func layout(for workspace: AppWorkspace? = nil) -> PanelLayout {
        let ws = workspace ?? self.workspace
        return layouts[ws.rawValue] ?? Self.defaultLayout(for: ws)
    }

    func updateLayout(_ workspace: AppWorkspace? = nil, _ mutate: (inout PanelLayout) -> Void) {
        let ws = workspace ?? self.workspace
        var layout = self.layout(for: ws)
        mutate(&layout)
        layouts[ws.rawValue] = layout
        persist()
    }

    func binding<T>(_ workspace: AppWorkspace? = nil, _ keyPath: WritableKeyPath<PanelLayout, T>) -> Binding<T> {
        let ws = workspace ?? self.workspace
        return Binding(
            get: { self.layout(for: ws)[keyPath: keyPath] },
            set: { newValue in self.updateLayout(ws) { $0[keyPath: keyPath] = newValue } }
        )
    }

    func layoutBinding<T>(_ keyPath: WritableKeyPath<PanelLayout, T>) -> Binding<T> {
        binding(workspace, keyPath)
    }

    func resolvedSidebarTab(for workspace: AppWorkspace? = nil) -> SidebarTab {
        let ws = workspace ?? self.workspace
        let raw = layout(for: ws).leftTab
        if let tab = SidebarTab(rawValue: raw), ws.sidebarTabs.contains(tab) { return tab }
        return ws.defaultSidebarTab
    }

    func resolvedBottomTab(for workspace: AppWorkspace? = nil) -> BottomPanelTab {
        let ws = workspace ?? self.workspace
        let raw = layout(for: ws).bottomTab
        if let tab = BottomPanelTab(rawValue: raw), ws.bottomTabs.contains(tab) { return tab }
        return ws.defaultBottomTab
    }

    func setSidebarTab(_ tab: SidebarTab, for workspace: AppWorkspace? = nil) {
        updateLayout(workspace) { $0.leftTab = tab.rawValue }
    }

    func setBottomTab(_ tab: BottomPanelTab, for workspace: AppWorkspace? = nil) {
        updateLayout(workspace) { $0.bottomTab = tab.rawValue }
    }

    // MARK: Document tabs

    var activeDocument: DesignDocumentKind { workspace.documentKind }

    func isDocumentOpen(_ document: DesignDocumentKind) -> Bool {
        openDocuments.contains(document)
    }

    func canCloseDocument(_ document: DesignDocumentKind) -> Bool {
        document != .project && openDocuments.contains(document)
    }

    /// Opens the document tab if needed and activates its workspace.
    func openDocument(_ document: DesignDocumentKind) {
        if !openDocuments.contains(document) { openDocuments.append(document) }
        selectWorkspace(document.workspace)
    }

    func activateDocument(_ document: DesignDocumentKind) {
        guard openDocuments.contains(document) else { openDocument(document); return }
        guard workspace != document.workspace else { return }
        workspace = document.workspace
        persist()
    }

    /// Closing the active document activates its neighbour. The Project tab is pinned.
    func closeDocument(_ document: DesignDocumentKind) {
        guard canCloseDocument(document), let index = openDocuments.firstIndex(of: document) else { return }
        let wasActive = workspace == document.workspace
        openDocuments.remove(at: index)
        if wasActive {
            let nextIndex = min(index, openDocuments.count - 1)
            let next = nextIndex >= 0 ? openDocuments[nextIndex] : .project
            workspace = next.workspace
        }
        persist()
    }

    /// Whether `document` can move by `offset` tab positions. The Project tab is pinned.
    func canMoveDocument(_ document: DesignDocumentKind, by offset: Int) -> Bool {
        guard document != .project, offset != 0,
              let from = openDocuments.firstIndex(of: document) else { return false }
        let destination = min(openDocuments.count - 1, max(1, from + offset))
        return destination != from
    }

    /// Moves a document tab by a relative offset, keeping the Project tab pinned.
    @discardableResult
    func moveDocument(_ document: DesignDocumentKind, by offset: Int) -> Bool {
        guard canMoveDocument(document, by: offset),
              let from = openDocuments.firstIndex(of: document) else { return false }
        let destination = min(openDocuments.count - 1, max(1, from + offset))
        openDocuments.remove(at: from)
        openDocuments.insert(document, at: destination)
        persist()
        return true
    }

    /// Moves a document tab to the position of `target` (used by tab drag reordering).
    @discardableResult
    func moveDocument(_ document: DesignDocumentKind, to target: DesignDocumentKind) -> Bool {
        guard document != .project, target != .project, document != target,
              let from = openDocuments.firstIndex(of: document),
              let targetIndex = openDocuments.firstIndex(of: target) else { return false }
        openDocuments.remove(at: from)
        let insertion = min(targetIndex, openDocuments.count)
        openDocuments.insert(document, at: insertion)
        persist()
        return true
    }

    func selectWorkspace(_ workspace: AppWorkspace) {
        let document = workspace.documentKind
        var changed = false
        if !openDocuments.contains(document) {
            openDocuments.append(document); changed = true
        }
        if self.workspace != workspace {
            self.workspace = workspace; changed = true
        }
        if changed { persist() }
    }

    /// Removes the Simulation tab and leaves the Simulation workspace when the
    /// current circuit has no components the simulator can run.
    func reconcileSimulationAvailability(canSimulate: Bool) {
        guard !canSimulate else { return }
        var changed = false
        if openDocuments.contains(.simulation) {
            openDocuments.removeAll { $0 == .simulation }
            changed = true
        }
        if workspace == .simulation {
            workspace = .design
            changed = true
        }
        if changed { persist() }
    }

    // MARK: Recent projects

    func recordRecentProject(_ url: URL, name: String) {
        let path = url.standardizedFileURL.path
        recentProjects.removeAll { $0.path == path }
        recentProjects.insert(RecentProject(path: path, name: name, lastOpened: Date()), at: 0)
        if recentProjects.count > Self.recentLimit {
            recentProjects.removeLast(recentProjects.count - Self.recentLimit)
        }
        persistRecents()
    }

    func removeRecentProject(_ recent: RecentProject) {
        recentProjects.removeAll { $0.path == recent.path }
        persistRecents()
    }

    private func persistRecents() {
        if let data = try? JSONEncoder().encode(recentProjects) {
            defaults.set(data, forKey: Self.recentKey)
        }
    }

    // MARK: Ribbon & browser disclosure

    func setRibbonVisible(_ visible: Bool) {
        guard ribbonVisible != visible else { return }
        ribbonVisible = visible
        persist()
    }

    func toggleRibbon() { setRibbonVisible(!ribbonVisible) }

    func isBrowserSectionExpanded(_ section: DesignBrowserSection) -> Bool {
        expandedBrowserSections.contains(section.rawValue)
    }

    func setBrowserSection(_ section: DesignBrowserSection, expanded: Bool) {
        if expanded { expandedBrowserSections.insert(section.rawValue) }
        else { expandedBrowserSections.remove(section.rawValue) }
        persist()
    }

    func toggleBrowserSection(_ section: DesignBrowserSection) {
        setBrowserSection(section, expanded: !isBrowserSectionExpanded(section))
    }

    func togglePanel(_ panel: PanelKind, for workspace: AppWorkspace? = nil) {
        updateLayout(workspace) { layout in
            switch panel {
            case .left: layout.leftVisible.toggle()
            case .right: layout.rightVisible.toggle()
            case .bottom: layout.bottomVisible.toggle()
            }
        }
    }

    func isPanelVisible(_ panel: PanelKind, for workspace: AppWorkspace? = nil) -> Bool {
        let layout = layout(for: workspace)
        switch panel {
        case .left: return layout.leftVisible
        case .right: return layout.rightVisible
        case .bottom: return layout.bottomVisible
        }
    }

    func isDetached(_ kind: DetachedEditorKind) -> Bool { detached.contains(kind.rawValue) }

    func setDetached(_ kind: DetachedEditorKind, _ value: Bool) {
        if value { detached.insert(kind.rawValue) } else { detached.remove(kind.rawValue) }
    }

    func isSectionVisible(_ section: ToolbarSection) -> Bool {
        visibleToolbarSections.contains(section.rawValue)
    }

    func setSection(_ section: ToolbarSection, visible: Bool) {
        if visible { visibleToolbarSections.insert(section.rawValue) }
        else { visibleToolbarSections.remove(section.rawValue) }
        persist()
    }

    func resetToolbar() {
        visibleToolbarSections = Set(ToolbarSection.allCases.map(\.rawValue))
        persist()
    }

    private func persist() {
        let payload = Persisted(workspace: workspace.rawValue, layouts: layouts,
                                toolbarSections: Array(visibleToolbarSections).sorted(),
                                openDocuments: openDocuments.map(\.rawValue),
                                ribbonVisible: ribbonVisible,
                                expandedBrowserSections: Array(expandedBrowserSections).sorted())
        if let data = try? JSONEncoder().encode(payload) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

/// Presentation state for the schematic editor. Owned by Workspace so it survives
/// workspace switches, detaching and reattaching. Document data and undo history
/// stay in the shared ECADProjectStore.
@Observable @MainActor final class SchematicEditorState {
    var sheet: UUID = ECADSheet.rootID
    var tool: SchematicTool = .select
    var selection: SchematicSelection?
    var multiSelection: Set<SchematicSelection> = []
    var status = "Ready"
    var grid = 2.54
    var snapEnabled = true
    var gridVisible = true
    var fitRequest = 0
    var focusRequest = 0
    var zoomRequest = 0
    var zoomToSelectionRequest = 0
    var pendingKind: PartKind?
    var pendingDefinition: ComponentDefinition?
    var designator = ""
    var value = ""
    var editingFootprintID: UUID?
    var showIssues = true
    @ObservationIgnored let camera = CanvasCamera()

    func selectOnly(_ item: SchematicSelection?) {
        selection = item
        multiSelection = item.map { [$0] } ?? []
    }

    func toggle(_ item: SchematicSelection) {
        if multiSelection.contains(item) {
            multiSelection.remove(item)
            if selection == item { selection = multiSelection.first }
        } else {
            multiSelection.insert(item)
            selection = item
        }
    }

    func setSelection(_ items: Set<SchematicSelection>, primary: SchematicSelection?) {
        multiSelection = items
        if let primary, items.contains(primary) {
            selection = primary
        } else if let current = selection, items.contains(current) {
            // keep the existing primary
        } else {
            selection = items.first
        }
    }

    func clearSelection() { selectOnly(nil) }

    var selectedComponents: [UUID] {
        multiSelection.compactMap { item in
            if case let .component(id) = item { return id }
            return nil
        }
    }

    func cancelPendingPlacement() {
        pendingKind = nil
        pendingDefinition = nil
    }

    func requestFit() { fitRequest += 1 }
    func requestZoomIn() { zoomRequest += 1 }
    func requestZoomOut() { zoomRequest -= 1 }
    func requestZoomToSelection() { zoomToSelectionRequest += 1 }

    func navigate(_ id: UUID) {
        sheet = id
        clearSelection()
        tool = .select
        requestFit()
    }

    func resetForNewDocument() {
        sheet = ECADSheet.rootID
        tool = .select
        clearSelection()
        pendingKind = nil
        pendingDefinition = nil
        status = "Ready"
        camera.center = nil
        camera.scale = nil
        requestFit()
    }
}
