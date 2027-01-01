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
                workspaceToolbar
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
                }
                .padding(.vertical, 4)
            }
            .frame(maxWidth: 680, alignment: .leading)
            addDocumentMenu
            WindowDragView()
                .frame(minWidth: 24, maxWidth: .infinity, minHeight: 30, maxHeight: .infinity)
        }
        .padding(.leading, 78)
        .padding(.trailing, 8)
        .frame(height: 38)
        .background(Color(nsColor: PSColor.toolbar))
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

    // MARK: - Row 2: workspaces + quick tools

    private var workspaceToolbar: some View {
        let shell = model.shell
        return HStack(spacing: 0) {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        toolbarSections()
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 6)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .leading)
                }
                .scrollIndicators(.hidden)
            }
            PSVHairline().frame(height: 18)
            PSIconButton(icon: shell.ribbonVisible ? "chevron.up" : "chevron.down",
                         title: shell.ribbonVisible ? "Collapse ribbon" : "Expand ribbon",
                         selected: shell.ribbonVisible) {
                shell.toggleRibbon()
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 34)
        .background(Color(nsColor: PSColor.toolbar))
    }

    @ViewBuilder
    private func toolbarSections() -> some View {
        let shell = model.shell
        let visible = ToolbarSection.allCases.filter { section in
            guard section != .project, shell.isSectionVisible(section) else { return false }
            switch section {
            case .simulation: return model.canSimulate
            case .workspace: return shell.workspace.detachableEditor != nil
            default: return true
            }
        }
        if visible.isEmpty {
            HStack(spacing: 4) {
                Text("All toolbar sections are hidden.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                PSLabelButton(title: "Reset Toolbar", icon: "arrow.counterclockwise") { shell.resetToolbar() }
            }
        } else {
            ForEach(Array(visible.enumerated()), id: \.element) { index, section in
                if index > 0 { PSVDivider() }
                toolbarSection(section)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    @ViewBuilder
    private func toolbarSection(_ section: ToolbarSection) -> some View {
        switch section {
        case .project: EmptyView()
        case .edit: editTools
        case .simulation: simulationTools
        case .workspace: workspaceTools
        case .commands: commandTools
        case .view: viewTools
        }
    }

    private var editTools: some View {
        HStack(spacing: 2) {
            PSIconButton(icon: "arrow.uturn.backward", title: "Undo (⌘Z)", enabled: model.canUndoActive) {
                model.workspaceUndo()
            }
            PSIconButton(icon: "arrow.uturn.forward", title: "Redo (⇧⌘Z)", enabled: model.canRedoActive) {
                model.workspaceRedo()
            }
        }
    }

    private var simulationTools: some View {
        HStack(spacing: 2) {
            PSIconButton(icon: "play.fill", title: "Run simulation (⇧⌘R)",
                         enabled: model.canSimulate && model.state != "Compiling") {
                model.run()
            }
            PSIconButton(icon: model.state == "Paused" ? "play.fill" : "pause.fill",
                         title: model.state == "Paused" ? "Resume simulation" : "Pause simulation",
                         enabled: ["Running", "Paused"].contains(model.state)) {
                if model.state == "Paused" { model.resume() } else { model.pause() }
            }
            PSIconButton(icon: "stop.fill", title: "Stop simulation", enabled: model.state != "Stopped") {
                model.stop()
            }
            PSIconButton(icon: "arrow.counterclockwise", title: "Reset simulation",
                         enabled: model.canSimulate && model.state != "Compiling") {
                model.run()
            }
            HStack(spacing: 5) {
                Circle().fill(simulationColor).frame(width: 7, height: 7)
                Text(model.state)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if model.stale { PSBadge(text: "Code changed", color: .orange) }
            }
            .padding(.leading, 3)
        }
    }

    @ViewBuilder
    private var workspaceTools: some View {
        let shell = model.shell
        if let kind = shell.workspace.detachableEditor {
            let detached = shell.isDetached(kind)
            PSIconButton(icon: detached ? "pip.enter" : "macwindow.on.rectangle",
                         title: detached ? "Attach \(kind.title) to workspace" : "Detach \(kind.title) to its own window",
                         selected: detached) {
                model.toggleDetached(kind)
            }
        }
    }

    @ViewBuilder
    private var commandTools: some View {
        switch model.shell.workspace {
        case .design: designCommandTools
        case .schematic: schematicCommandTools
        case .pcb: pcbCommandTools
        case .board3D: board3DCommandTools
        case .simulation: simulationCommandTools
        case .library: libraryCommandTools
        }
    }

    private var designCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "Check", icon: "checkmark.shield") { model.checkSchematic() }
            PSLabelButton(title: "Component", icon: "square.stack.3d.up") { model.editComponent() }
            PSIconButton(icon: "square.stack.3d.up", title: "Legacy PCB editor", selected: model.pcbMode) {
                model.pcbMode.toggle()
            }
        }
    }

    private var schematicCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "Select", icon: "cursorarrow", selected: model.schematic.tool == .select) {
                model.setSchematicTool(.select)
            }
            PSLabelButton(title: "Wire", icon: "point.topleft.down.to.point.bottomright.curvepath",
                          selected: model.schematic.tool == .wire) { model.setSchematicTool(.wire) }
            PSLabelButton(title: "Label", icon: "tag", selected: model.schematic.tool == .label) {
                model.setSchematicTool(.label)
            }
            PSIconButton(icon: "arrow.up.left.and.arrow.down.right", title: "Fit sheet (⌘0)") {
                model.schematic.requestFit()
            }
            PSIconButton(icon: "scope", title: "Zoom to selection",
                         enabled: !model.schematic.multiSelection.isEmpty) {
                model.schematic.requestZoomToSelection()
            }
        }
    }

    private var pcbCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "Route", icon: "point.topleft.down.to.point.bottomright.curvepath",
                          selected: model.pcb.tool == .route) { model.setPCBTool(.route) }
            PSLabelButton(title: model.pcb.autorouting ? "Routing…" : "Autoroute", icon: "wand.and.stars",
                          enabled: !model.pcb.autorouting && !model.ecad.snapshot.airwires.isEmpty) {
                model.pcb.autoroute(store: model.ecad)
            }
            PSLabelButton(title: "Rules", icon: "ruler") { model.pcb.showingRulesEditor = true }
            PSIconButton(icon: "arrow.up.left.and.arrow.down.right", title: "Fit board (⌘0)") {
                model.pcb.fitRequest += 1
            }
            PSIconButton(icon: "scope", title: "Zoom to selection",
                         enabled: !model.pcb.effectiveSelection.isEmpty) {
                model.pcb.zoomToSelectionRequest += 1
            }
        }
    }

    private var board3DCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right") { model.board3D.fit() }
            PSLabelButton(title: "Fabrication", icon: "shippingbox", enabled: !model.board3D.exporting) {
                model.exportManufacturingFiles(fabrication: true)
            }
            PSLabelButton(title: "BOM", icon: "list.bullet.rectangle", enabled: !model.board3D.exporting) {
                model.exportManufacturingFiles(fabrication: false)
            }
        }
    }

    private var simulationCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "Serial", icon: "cable.connector") { model.showBottomTab(.serial) }
            PSLabelButton(title: "Sim Log", icon: "terminal") { model.showBottomTab(.simulation) }
            PSLabelButton(title: "Waveforms", icon: "chart.xyaxis.line") { model.showBottomTab(.waveforms) }
            PSLabelButton(title: "Schematic", icon: AppWorkspace.schematic.icon) { model.revealEditor(.schematic) }
        }
    }

    private var libraryCommandTools: some View {
        HStack(spacing: 2) {
            PSLabelButton(title: "New Component", icon: "plus.square") { model.editComponent() }
            PSLabelButton(title: "Import", icon: "tray.and.arrow.down") {
                if let definition = model.importCAD() { model.editComponent(definition) }
            }
            PSIconButton(icon: "books.vertical", title: "Return to Electronics Design") {
                model.openWorkspace(.design)
            }
        }
    }

    private var viewTools: some View {
        let shell = model.shell
        let customizerShown = shell.toolbarCustomizerVisible
        return HStack(spacing: 2) {
            ForEach(PanelKind.allCases) { panel in
                PSIconButton(icon: panel.icon,
                             title: "\(shell.isPanelVisible(panel) ? "Hide" : "Show") \(panel.title)",
                             selected: shell.isPanelVisible(panel)) {
                    shell.togglePanel(panel)
                }
            }
            PSIconButton(icon: "command", title: "Command palette (⌘K)") { shell.paletteVisible = true }
            PSIconButton(icon: "slider.horizontal.3", title: "Customize toolbar", selected: customizerShown) {
                shell.toolbarCustomizerVisible.toggle()
            }
            .popover(isPresented: Binding(get: { customizerShown },
                                          set: { shell.toolbarCustomizerVisible = $0 }),
                     arrowEdge: .bottom) {
                ToolbarCustomizer(model: model)
            }
        }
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
                Spacer(minLength: 8)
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
                if model.canSimulate {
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

    private func openWorkspace(_ workspace: AppWorkspace) {
        model.openWorkspace(workspace)
    }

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
            Text("Customize Toolbar").font(.system(size: 12.5, weight: .semibold))
            Text("Show or hide toolbar sections. Layout and panels are remembered per workspace.")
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
                Button("Reset Toolbar") { shell.resetToolbar() }.controlSize(.small)
                Spacer()
                Button("Done") { shell.toolbarCustomizerVisible = false }
                    .controlSize(.small).keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
        .frame(width: 250)
    }
}
