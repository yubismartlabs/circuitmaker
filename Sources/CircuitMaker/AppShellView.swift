import SwiftUI
import AppKit
import ECADCore

/// Root window content: a compact native CAD shell with document tabs, a contextual
/// ribbon, collapsible browser / inspector / output panels, and a command palette.
struct AppShellView: View {
    @ObservedObject var model: Workspace

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                titleRow
                PSHairline()
                if model.shell.ribbonVisible {
                    ContextRibbon(model: model)
                    PSHairline()
                }
                workspaceArea
                installBanner
                statusBar
            }
            if model.shell.paletteVisible {
                CommandPaletteOverlay(model: model)
            }
        }
        .background(Color(nsColor: PSColor.window))
        .frame(minWidth: 1120, minHeight: 660)
        .sheet(isPresented: $model.showingBuilder) {
            if let definition = model.builder {
                ComponentBuilder(model: model, definition: definition)
            }
        }
        .alert("CircuitMaker", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .background(WindowAccessor { window in
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.isMovableByWindowBackground = false
            window.tabbingMode = .disallowed
        })
        .onAppear {
            model.pcb.changed(model.ecad)
            model.detachedWindows.attach(model: model)
            model.detachedWindows.syncTitles()
            if model.shell.workspace == .library { model.markLibraryViewed() }
        }
        .onChange(of: model.ecad.snapshot) { _, _ in
            model.pcb.changed(model.ecad)
        }
        .onChange(of: model.shell.workspace) { _, workspace in
            if workspace == .library { model.markLibraryViewed() }
        }
        .onChange(of: model.name) { _, _ in
            model.detachedWindows.syncTitles()
        }
        .onReceive(NotificationCenter.default.publisher(for: .circuitMakerShowInSchematic)) { notification in
            guard let id = notification.object as? UUID,
                  let component = model.ecad.components.first(where: { $0.id == id }) else { return }
            model.schematic.cancelPendingPlacement()
            model.schematic.tool = .select
            model.schematic.sheet = component.sheetID
            model.schematic.selectOnly(.component(id))
            model.ecad.select(.component(id), from: .pcb)
            model.schematic.focusRequest += 1
            model.revealEditor(.schematic)
        }
    }

    // MARK: - Row 1: project controls + document tabs

    private var titleRow: some View {
        let shell = model.shell
        return HStack(spacing: 6) {
            if shell.isSectionVisible(.project) {
                HStack(spacing: 2) {
                    PSIconButton(icon: "house", title: "Welcome page") { model.showWelcome() }
                    PSToolMenu(icon: "plus.square", help: "New project") {
                        Button("Blank project") { model.newBlank() }
                        Divider()
                        ForEach(Example.allCases) { example in
                            Button(example.rawValue) { model.new(example) }
                        }
                    }
                    PSIconButton(icon: "folder", title: "Open sketch folder (⌘O)") { model.open() }
                    PSIconButton(icon: "square.and.arrow.down", title: "Save project (⌘S)") { model.save() }
                }
                .fixedSize()
                PSVHairline().frame(height: 16)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(shell.openDocuments.filter { $0 != .simulation || model.canSimulate }) { document in
                        documentTab(document)
                    }
                    addDocumentMenu
                }
                .padding(.vertical, 4)
            }
            .frame(maxWidth: 620, alignment: .leading)
            WindowDragView()
                .frame(minWidth: 16, maxWidth: .infinity, minHeight: 30, maxHeight: .infinity)
            titleBarActions
        }
        .padding(.leading, 78)
        .padding(.trailing, 8)
        .frame(height: 38)
        .background(Color(nsColor: PSColor.toolbar))
    }

    /// Global utilities that are not specific to a single workspace: the command
    /// palette, panel visibility, and ribbon visibility/customization.
    private var titleBarActions: some View {
        let shell = model.shell
        return HStack(spacing: 4) {
            Button {
                shell.paletteVisible = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                    Text("Commands")
                        .font(.system(size: 11, weight: .medium))
                    Text("⌘K")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 7).frame(height: 24)
                .foregroundStyle(Color.primary.opacity(0.84))
                .background(Color(nsColor: PSColor.well).opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Command palette (⌘K)")

            PSToolMenu(icon: "rectangle.3.group", help: "Panels and layout") {
                ForEach(PanelKind.allCases) { panel in
                    Button {
                        shell.togglePanel(panel)
                    } label: {
                        HStack {
                            Text(shell.isPanelVisible(panel) ? "Hide \(panel.title)" : "Show \(panel.title)")
                            Spacer()
                            if shell.isPanelVisible(panel) {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button(shell.ribbonVisible ? "Hide Ribbon" : "Show Ribbon") { shell.toggleRibbon() }
                Button("Customize Ribbon…") { shell.toolbarCustomizerVisible = true }
                Button("Reset Ribbon") { shell.resetToolbar() }
            }
            .popover(isPresented: Binding(get: { shell.toolbarCustomizerVisible },
                                          set: { shell.toolbarCustomizerVisible = $0 }),
                     arrowEdge: .bottom) {
                ToolbarCustomizer(model: model)
            }

            PSIconButton(icon: shell.ribbonVisible ? "chevron.up" : "chevron.down",
                         title: shell.ribbonVisible ? "Collapse ribbon" : "Expand ribbon",
                         selected: shell.ribbonVisible) {
                shell.toggleRibbon()
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private func documentTab(_ document: DesignDocumentKind) -> some View {
        let active = model.shell.activeDocument == document
        let title = document == .project ? model.name : document.compactTitle
        let icon = document == .project ? AppWorkspace.design.icon : document.icon
        let libraryChanged = document == .library && model.hasLocalLibraryChanges
        let help = (document == .project ? "Project · \(model.name)" : "\(document.title) document")
            + (libraryChanged ? " · local library updated" : "")
        let tab = DocumentTab(
            title: title,
            icon: icon,
            active: active,
            dirty: model.hasUnsavedChanges || libraryChanged,
            closable: model.shell.canCloseDocument(document),
            help: help,
            canMoveLeft: model.shell.canMoveDocument(document, by: -1),
            canMoveRight: model.shell.canMoveDocument(document, by: 1),
            activate: {
                model.openDocument(document)
            },
            close: { model.shell.closeDocument(document) },
            moveLeft: { model.shell.moveDocument(document, by: -1) },
            moveRight: { model.shell.moveDocument(document, by: 1) }
        )
        if document == .project {
            tab
        } else {
            tab
                .draggable(document.rawValue)
                .dropDestination(for: String.self) { items, _ in
                    guard let raw = items.first,
                          let dragged = DesignDocumentKind(rawValue: raw) else { return false }
                    return model.shell.moveDocument(dragged, to: document)
                }
        }
    }

    private var addDocumentMenu: some View {
        let shell = model.shell
        let available = DesignDocumentKind.allCases.filter {
            !shell.isDocumentOpen($0) && ($0 != .simulation || model.canSimulate)
        }
        return Menu {
            if available.isEmpty {
                Text("All documents are open")
            } else {
                ForEach(available) { document in
                    Button(document.title) { openDocument(document) }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 24)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Open a document tab")
    }

    // MARK: - Workspace layout

    private var workspaceArea: some View {
        let shell = model.shell
        let layout = shell.layout()
        let showRight = layout.rightVisible && !(shell.workspace == .design && model.pcbMode)
        return GeometryReader { geo in
            HStack(spacing: 0) {
                if layout.leftVisible {
                    DesignBrowserView(model: model)
                        .frame(width: layout.leftWidth)
                        .frame(maxHeight: .infinity)
                    PanelResizeHandle(axis: .vertical, onDrag: { dx in
                        shell.updateLayout { $0.resizeLeft(by: Double(dx)) }
                    }, onDoubleClick: {
                        shell.togglePanel(.left)
                    })
                    .frame(width: 5)
                    .frame(maxHeight: .infinity)
                }
                VStack(spacing: 0) {
                    syncBanner
                    centerWorkspace
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if layout.bottomVisible {
                        PanelResizeHandle(axis: .horizontal, onDrag: { dy in
                            shell.updateLayout { $0.resizeBottom(by: Double(dy)) }
                        }, onDoubleClick: {
                            shell.togglePanel(.bottom)
                        })
                        .frame(height: 5)
                        .frame(maxWidth: .infinity)
                        BottomPanel(model: model)
                            .frame(height: layout.bottomHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showRight {
                    PanelResizeHandle(axis: .vertical, onDrag: { dx in
                        shell.updateLayout { $0.resizeRight(by: Double(dx)) }
                    }, onDoubleClick: {
                        shell.togglePanel(.right)
                    })
                    .frame(width: 5)
                    .frame(maxHeight: .infinity)
                    inspector
                        .frame(width: layout.rightWidth)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .sheet(isPresented: $model.showingSyncReview) {
            SyncReviewSheet(model: model)
        }
    }

    // MARK: - Schematic → PCB sync banner

    @ViewBuilder
    private var syncBanner: some View {
        if model.shell.workspace == .pcb {
            let plan = model.syncPlan
            if !plan.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(.orange)
                        Text(syncPendingSummary(plan))
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        if !plan.conflicts.isEmpty {
                            PSBadge(text: "\(plan.conflicts.count) conflict\(plan.conflicts.count == 1 ? "" : "s")", color: .orange)
                        }
                        Spacer(minLength: 6)
                        PSLabelButton(title: "Review…", icon: "list.bullet.rectangle") {
                            model.showingSyncReview = true
                        }
                        PSLabelButton(title: "Update PCB", icon: "arrow.triangle.2.circlepath", tint: .orange) {
                            model.applySyncToPCB()
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Color.orange.opacity(0.10))
                    PSHairline()
                }
            } else if !model.lastSyncConflicts.isEmpty {
                let count = model.lastSyncConflicts.count
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5)).foregroundStyle(.orange)
                        Text("Last PCB update flagged \(count) routing item\(count == 1 ? "" : "s") for review.")
                            .font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 6)
                        PSLabelButton(title: "Review", icon: "list.bullet.rectangle") {
                            model.showingSyncReview = true
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.orange.opacity(0.07))
                    PSHairline()
                }
            }
        }
    }

    private func syncPendingSummary(_ plan: ECADSyncPlan) -> String {
        var parts: [String] = []
        if plan.componentChangeCount > 0 {
            parts.append("\(plan.componentChangeCount) component change\(plan.componentChangeCount == 1 ? "" : "s")")
        }
        if plan.netChangeCount > 0 {
            parts.append("\(plan.netChangeCount) net change\(plan.netChangeCount == 1 ? "" : "s")")
        }
        guard !parts.isEmpty else { return "Schematic → PCB routing review pending" }
        return "Schematic changes pending: " + parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var centerWorkspace: some View {
        switch model.shell.workspace {
        case .design: DesignWorkspaceView(model: model)
        case .schematic: SchematicWorkspaceView(model: model)
        case .pcb: PCBLayoutWorkspaceView(model: model)
        case .board3D: Board3DWorkspaceView(model: model)
        case .simulation: SimulationWorkspaceView(model: model)
        case .library: LibraryWorkspaceView(model: model)
        }
    }

    @ViewBuilder
    private var inspector: some View {
        switch model.shell.workspace {
        case .design: DesignInspector(model: model)
        case .schematic: SchematicInspector(model: model)
        case .pcb: PCBInspector(model: model)
        case .board3D: Board3DInspector(model: model)
        case .simulation: SimulationInspector(model: model)
        case .library: LibraryInspector(model: model)
        }
    }

    // MARK: - Install banner

    @ViewBuilder
    private var installBanner: some View {
        if model.installing || model.toolStatus == "Installation failed" || model.toolStatus == "Installation cancelled" {
            PSHairline()
            HStack(spacing: 10) {
                if model.installing {
                    if let fraction = model.installUpdate?.fraction {
                        ProgressView(value: fraction).frame(width: 100)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                }
                Text(model.installUpdate?.stage ?? model.toolStatus)
                    .font(.system(size: 11, weight: .medium))
                Text(model.installUpdate?.detail ?? "")
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                SettingsLink { Text("Details") }
                if model.installing { Button("Cancel") { model.cancelInstall() } }
            }
            .controlSize(.small)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Color(nsColor: PSColor.toolbar))
        }
    }

    // MARK: - Status bar

    /// Single status bar for the whole workspace: identity and save state on the
    /// left, contextual tool guidance in the middle, and live counts on the right.
    /// Workspace views no longer draw their own duplicate status strips.
    private var statusBar: some View {
        let shell = model.shell
        return VStack(spacing: 0) {
            PSHairline()
            HStack(spacing: 8) {
                Image(systemName: shell.workspace.icon)
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                Text(shell.workspace.title).font(.system(size: 10.5, weight: .medium))
                miniDivider
                Text(model.name)
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                saveState
                if let hint = workspaceHint {
                    miniDivider
                    Text(hint)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                        .layoutPriority(-1)
                }
                if showsWireCancel {
                    Button("Cancel") { model.cancelWire() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(PSColor.accent)
                }
                if model.stale {
                    PSBadge(text: "Code changed", color: .orange)
                }
                Spacer(minLength: 8)
                if let status = workspaceStatus {
                    Text(status)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.tail)
                    miniDivider
                }
                if let summary = workspaceSummary {
                    Text(summary)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !shell.detached.isEmpty {
                    Button {
                        if let kind = shell.workspace.detachableEditor, shell.isDetached(kind) {
                            model.detachedWindows.bringForward(kind)
                        } else if let kind = DetachedEditorKind.allCases.first(where: { shell.isDetached($0) }) {
                            model.detachedWindows.bringForward(kind)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "macwindow.on.rectangle").font(.system(size: 10))
                            Text(detachedSummary(shell)).font(.system(size: 10.5))
                        }
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Bring detached editor forward")
                }
                if model.installing { ProgressView().controlSize(.mini) }
                if model.canSimulate, shell.workspace == .design || shell.workspace == .simulation {
                    HStack(spacing: 5) {
                        Circle().fill(simulationColor).frame(width: 6, height: 6)
                        Text(model.state).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: 23)
            .background(Color(nsColor: PSColor.toolbar))
        }
    }

    private var workspaceHint: String? {
        switch model.shell.workspace {
        case .design, .simulation:
            if model.mode == "Wire" {
                return model.reconnect != nil ? "Click the new connection point."
                    : model.pendingPin == nil ? "Click a pin or hole to start a wire."
                    : "Click the destination pin or hole."
            }
            if model.mode == "Interact" {
                return "Press buttons on the canvas. Select a potentiometer to adjust it."
            }
            if model.shell.workspace == .simulation {
                switch model.state {
                case "Stopped": return "Run the simulation to compile, flash, and interact with the circuit live."
                case "Paused": return "Simulation paused. Resume or stop from the ribbon."
                case "Compiling": return "Compiling sketch and starting simulation…"
                default: return "Live: press buttons and adjust potentiometers on the canvas."
                }
            }
            if model.circuit.parts.isEmpty {
                return "Choose Place to add a part, or open the Library to browse components."
            }
            if let id = model.selection, model.circuit.wires.contains(where: { $0.id == id }) {
                return "Drag a wire handle to adjust its route. Reconnect or recolor it in the inspector."
            }
            return "Drag components · right-click for options · Space-drag to pan · ⌘-scroll to zoom"
        case .schematic:
            let editor = model.schematic
            if editor.tool != .select, let name = editor.pendingKind?.title ?? editor.pendingDefinition?.name {
                return "Click to place \(name). Escape cancels."
            }
            if model.ecad.components.isEmpty, editor.tool == .select {
                return "Place a component from the Library or import your circuit to start wiring."
            }
            return schematicToolHint(editor.tool)
        case .pcb:
            if model.ecad.components.isEmpty {
                return "Place components in the schematic or import your circuit, then arrange and route them here."
            }
            return model.pcb.status
        case .board3D:
            return model.board3D.status
        case .library:
            return nil
        }
    }

    /// Transient status from the active editor, folded into the single global
    /// status bar instead of a second workspace-local strip.
    private var workspaceStatus: String? {
        switch model.shell.workspace {
        case .schematic:
            let editor = model.schematic
            if editor.multiSelection.count > 1 { return "\(editor.multiSelection.count) selected" }
            return editor.status == "Ready" ? nil : editor.status
        case .pcb:
            return model.pcb.effectiveSelection.count > 1 ? "\(model.pcb.effectiveSelection.count) selected" : nil
        default:
            return nil
        }
    }

    private var showsWireCancel: Bool {
        let workspace = model.shell.workspace
        return (workspace == .design || workspace == .simulation) && model.mode == "Wire"
    }

    private var workspaceSummary: String? {
        switch model.shell.workspace {
        case .design, .simulation:
            return "\(model.circuit.parts.count) parts · \(model.circuit.wires.count) wires"
        case .schematic:
            let sheets = model.ecad.document.sheets.count
            let components = model.ecad.components.count
            return "\(sheets) sheet\(sheets == 1 ? "" : "s") · \(components) component\(components == 1 ? "" : "s")"
        case .pcb:
            let copper = model.ecad.document.traces.count + model.ecad.document.vias.count
            let grid = String(format: "%.2f", model.pcb.gridStep)
            return "Grid \(grid) mm · \(model.ecad.snapshot.airwires.count) unrouted · \(copper) copper"
        case .board3D:
            return "\(model.ecad.document.placements.count) placed · \(model.ecad.components.count) components"
        case .library:
            let builtIn = PartKind.allCases.filter { $0 != .custom }.count
            return "\(builtIn) built-in · \(model.customComponents.count) local"
        }
    }

    private var miniDivider: some View {
        Rectangle().fill(Color(nsColor: PSColor.hairline)).frame(width: 1, height: 12)
    }

    @ViewBuilder
    private var saveState: some View {
        if model.hasUnsavedChanges {
            HStack(spacing: 4) {
                Circle().fill(Color.orange).frame(width: 5, height: 5)
                Text("Unsaved changes").font(.system(size: 10.5)).foregroundStyle(.orange)
            }
        } else {
            Text(model.folder == nil ? "Draft" : "Saved")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private func detachedSummary(_ shell: WorkspaceShellModel) -> String {
        let names = DetachedEditorKind.allCases.filter { shell.isDetached($0) }.map(\.title)
        return "Detached: " + names.joined(separator: ", ")
    }

    private var simulationColor: Color {
        switch model.state {
        case "Running": return PSColor.success
        case "Paused": return PSColor.warning
        case "Compiling": return .blue
        default: return .secondary
        }
    }

    // MARK: - Actions

    private func openDocument(_ document: DesignDocumentKind) {
        model.openDocument(document)
    }
}

// MARK: - Document tab

private struct DocumentTab: View {
    let title: String
    let icon: String
    let active: Bool
    let dirty: Bool
    let closable: Bool
    let help: String
    let canMoveLeft: Bool
    let canMoveRight: Bool
    let activate: () -> Void
    let close: () -> Void
    let moveLeft: () -> Void
    let moveRight: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 3) {
            Button(action: activate) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(active ? Color.accentColor : Color.secondary)
                    Text(title)
                        .font(.system(size: 11, weight: active ? .medium : .regular))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.76))
                    if dirty {
                        Circle().fill(Color.orange).frame(width: 5, height: 5)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if closable && (hovered || active) {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close tab")
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, closable && (hovered || active) ? 2 : 7)
        .frame(height: 25)
        .background(active ? Color(nsColor: PSColor.panelRaised)
                    : (hovered ? Color(nsColor: PSColor.hover) : Color.clear),
                    in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5)
            .stroke(active ? Color(nsColor: PSColor.hairlineStrong) : Color.clear, lineWidth: 0.5))
        .onHover { hovered = $0 }
        .help(help)
        .contextMenu {
            if closable {
                Button("Close Tab") { close() }
                Divider()
                Button("Move Tab Left") { moveLeft() }
                    .disabled(!canMoveLeft)
                Button("Move Tab Right") { moveRight() }
                    .disabled(!canMoveRight)
            }
        }
    }
}

// MARK: - Toolbar customizer

struct ToolbarCustomizer: View {
    @ObservedObject var model: Workspace

    var body: some View {
        let shell = model.shell
        VStack(alignment: .leading, spacing: 9) {
            Text("Customize Ribbon").font(.system(size: 12.5, weight: .semibold))
            Text("Show or hide title bar project controls and contextual ribbon command groups. Panels stay available from the title bar menu.")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(ToolbarSection.allCases.filter { $0 != .simulation || model.canSimulate }) { section in
                    Toggle(isOn: Binding(get: { shell.isSectionVisible(section) },
                                         set: { shell.setSection(section, visible: $0) })) {
                        Text(section.title).font(.system(size: 11.5))
                    }
                    .toggleStyle(.checkbox)
                }
            }
            Divider()
            HStack {
                Button("Reset Ribbon") { shell.resetToolbar() }.controlSize(.small)
                Spacer()
                Button("Done") { shell.toolbarCustomizerVisible = false }
                    .controlSize(.small).keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}
