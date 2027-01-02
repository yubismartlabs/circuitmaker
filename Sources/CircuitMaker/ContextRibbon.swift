import SwiftUI
import ECADCore

// MARK: - Ribbon primitives

/// A titled group of commands in the contextual ribbon. The title sits beneath the
/// command row, mirroring the compact CAD ribbon convention. Each group draws a
/// trailing hairline so hidden groups never leave stray dividers behind.
struct PSRibbonGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 1) {
            HStack(alignment: .center, spacing: 1) {
                content()
            }
            .frame(height: 35)
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 3)
        }
        .padding(.horizontal, 7)
        .frame(height: 48)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color(nsColor: PSColor.hairline))
                .frame(width: 1, height: 28)
        }
    }
}

/// Icon-over-label ribbon button with optional selection state, tint, and count badge.
struct PSRibbonButton: View {
    let title: String
    let icon: String
    var help: String? = nil
    var selected = false
    var enabled = true
    var tint: Color? = nil
    var badge: String? = nil
    var disabledReason: String? = nil
    let action: () -> Void
    @State private var hovered = false

    private var helpText: String {
        enabled ? (help ?? title) : (disabledReason ?? help ?? "\(title) is currently unavailable.")
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 22, height: 17)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3.5).padding(.vertical, 0.5)
                            .background(Capsule().fill(Color.orange))
                            .offset(x: 7, y: -3)
                    }
                }
                Text(title)
                    .font(.system(size: 9.5, weight: .medium))
                    .lineLimit(1)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 44, minHeight: 35)
            .padding(.horizontal, 4)
            .foregroundStyle(!enabled ? Color.secondary.opacity(0.4)
                             : (selected ? Color.accentColor : (tint ?? Color.primary.opacity(0.86))))
            .background(selected ? Color.accentColor.opacity(0.14)
                        : (hovered && enabled ? Color(nsColor: PSColor.hover) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(helpText)
        .accessibilityLabel(title)
        .accessibilityHint(enabled ? (help ?? "") : helpText)
        .onHover { hovered = $0 }
    }
}

/// Icon-over-label ribbon menu; the menu contents are supplied by the caller.
struct PSRibbonMenu<Content: View>: View {
    let title: String
    let icon: String
    var help: String? = nil
    var selected = false
    var enabled = true
    var badge: String? = nil
    var disabledReason: String? = nil
    @ViewBuilder var content: () -> Content

    private var helpText: String {
        enabled ? (help ?? title) : (disabledReason ?? help ?? "\(title) is currently unavailable.")
    }

    var body: some View {
        Menu { content() } label: {
            VStack(spacing: 1) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(width: 22, height: 17)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3.5).padding(.vertical, 0.5)
                            .background(Capsule().fill(Color.orange))
                            .offset(x: 7, y: -3)
                    }
                }
                HStack(spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 9.5, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 46, minHeight: 35)
            .padding(.horizontal, 4)
            .foregroundStyle(enabled ? (selected ? Color.accentColor : Color.primary.opacity(0.86))
                                      : Color.secondary.opacity(0.4))
            .background(selected ? Color.accentColor.opacity(0.14) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!enabled)
        .help(helpText)
        .accessibilityLabel(title)
    }
}

// MARK: - Checked menu labels

extension Workspace {
    /// Menu item label with a leading checkmark column so active options line up.
    func checkLabel(_ title: String, selected: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 11)
                .opacity(selected ? 1 : 0)
            Text(title)
        }
    }
}

// MARK: - Contextual ribbon

/// Workspace-specific command ribbon. Every control maps to a real Workspace or
/// editor action. Groups change with the active workspace and can be hidden from
/// the Customize Ribbon popover. Global project, panel, and view utilities live in
/// the title bar and menu bar rather than a second toolbar row.
struct ContextRibbon: View {
    @ObservedObject var model: Workspace

    private var shell: WorkspaceShellModel { model.shell }

    var body: some View {
        if hasVisibleGroups {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    workspaceGroups
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 2)
                .frame(height: 48)
            }
            .frame(height: 48)
            .background(Color(nsColor: PSColor.toolbar))
        } else {
            HStack(spacing: 6) {
                Text("All ribbon groups are hidden.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                PSLabelButton(title: "Reset Ribbon", icon: "arrow.counterclockwise") { shell.resetToolbar() }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(Color(nsColor: PSColor.toolbar))
        }
    }

    private var hasVisibleGroups: Bool {
        switch shell.workspace {
        case .design:
            return shell.isSectionVisible(.commands)
                || shell.isSectionVisible(.edit)
                || (model.canSimulate && shell.isSectionVisible(.simulation))
        case .schematic, .pcb:
            return shell.isSectionVisible(.commands)
                || shell.isSectionVisible(.edit)
                || shell.isSectionVisible(.view)
                || shell.isSectionVisible(.workspace)
        case .board3D:
            return shell.isSectionVisible(.commands) || shell.isSectionVisible(.view)
        case .simulation:
            return (model.canSimulate && shell.isSectionVisible(.simulation))
                || shell.isSectionVisible(.view)
        case .library:
            return shell.isSectionVisible(.commands)
        }
    }

    @ViewBuilder
    private var workspaceGroups: some View {
        switch shell.workspace {
        case .design: designGroups
        case .schematic: schematicGroups
        case .pcb: pcbGroups
        case .board3D: board3DGroups
        case .simulation: simulationGroups
        case .library: libraryGroups
        }
    }

    // MARK: Design

    @ViewBuilder
    private var designGroups: some View {
        if shell.isSectionVisible(.commands) {
            PSRibbonGroup(title: "Firmware") {
                PSRibbonButton(title: "New File", icon: "doc.badge.plus") { model.newFile() }
            }
            PSRibbonGroup(title: "Circuit") {
                PSRibbonMenu(title: "Place", icon: "plus.square.on.square") {
                    ForEach(PartKind.allCases.filter { $0 != .custom }, id: \.self) { kind in
                        Button(kind.title) { model.add(kind) }
                            .disabled(kind == .uno && model.circuit.parts.contains { $0.kind == .uno })
                    }
                    if !model.customComponents.isEmpty {
                        Divider()
                        ForEach(model.customComponents, id: \.reference.hash) { definition in
                            Button(definition.name) { model.addCustom(definition) }
                        }
                    }
                }
                PSRibbonButton(title: "Check", icon: "checkmark.shield") { model.checkSchematic() }
                PSRibbonMenu(title: model.layout, icon: "rectangle.split.2x1",
                             help: "Editor layout") {
                    ForEach(["Circuit", "Split", "Code"], id: \.self) { layout in
                        Button { model.layout = layout } label: {
                            model.checkLabel(layout, selected: model.layout == layout)
                        }
                    }
                }
                PSRibbonButton(title: "Schematic", icon: "square.split.2x1",
                               help: "Toggle breadboard / schematic symbol view", selected: model.schematicView) {
                    model.schematicView.toggle()
                }
                PSRibbonMenu(title: "Tools", icon: "wrench.and.screwdriver",
                             help: "Component Builder and legacy PCB editor",
                             selected: model.pcbMode) {
                    Button("Component Builder…") { model.editComponent() }
                    Divider()
                    Button { model.pcbMode.toggle() } label: {
                        model.checkLabel(model.pcbMode ? "Return to Circuit" : "Open Legacy PCB Editor",
                                         selected: model.pcbMode)
                    }
                }
            }
        }
        if shell.isSectionVisible(.edit) {
            PSRibbonGroup(title: "Edit") {
                PSRibbonButton(title: "Undo", icon: "arrow.uturn.backward", enabled: model.canUndoActive,
                               disabledReason: "Nothing to undo.") { model.workspaceUndo() }
                PSRibbonButton(title: "Redo", icon: "arrow.uturn.forward", enabled: model.canRedoActive,
                               disabledReason: "Nothing to redo.") { model.workspaceRedo() }
            }
        }
        if model.canSimulate, shell.isSectionVisible(.simulation) {
            PSRibbonGroup(title: "Simulation") {
                simulationRunButtons
            }
        }
    }

    // MARK: Schematic

    @ViewBuilder
    private var schematicGroups: some View {
        if shell.isSectionVisible(.commands) {
            PSRibbonGroup(title: "Place") {
                PSRibbonMenu(title: "Component", icon: "plus.square.on.square") {
                    Button("Import Current Circuit…") { model.importCurrentCircuitIntoECAD() }
                    Divider()
                    ForEach(PartKind.allCases.filter { $0 != .custom }, id: \.self) { kind in
                        Button(kind.title) { model.armSchematicPlacement(kind: kind) }
                    }
                    if !model.customComponents.isEmpty {
                        Divider()
                        ForEach(model.customComponents, id: \.reference.hash) { definition in
                            Button(definition.name) { model.armSchematicPlacement(definition: definition) }
                        }
                    }
                }
                PSRibbonButton(title: "Select", icon: "cursorarrow",
                               selected: model.schematic.tool == .select) { model.setSchematicTool(.select) }
                PSRibbonButton(title: "Wire", icon: "point.topleft.down.to.point.bottomright.curvepath",
                               selected: model.schematic.tool == .wire) { model.setSchematicTool(.wire) }
                PSRibbonButton(title: "Label", icon: "tag",
                               selected: model.schematic.tool == .label) { model.setSchematicTool(.label) }
                PSRibbonMenu(title: "More", icon: "ellipsis.circle",
                             selected: [.bus, .entry, .port, .power, .ground, .junction, .text, .sheet].contains(model.schematic.tool)) {
                    schematicToolItem("Bus", icon: "line.3.horizontal", tool: .bus)
                    schematicToolItem("Bus Entry", icon: "arrow.turn.down.right", tool: .entry)
                    schematicToolItem("Junction", icon: "circle.hexagongrid", tool: .junction)
                    schematicToolItem("Net Label", icon: "tag", tool: .label)
                    schematicToolItem("Power", icon: "bolt", tool: .power)
                    schematicToolItem("Ground", icon: "arrow.down.to.line", tool: .ground)
                    schematicToolItem("Sheet Port", icon: "rectangle.portrait.and.arrow.right", tool: .port)
                    schematicToolItem("Sheet", icon: "doc.on.doc", tool: .sheet)
                    schematicToolItem("Text", icon: "textformat", tool: .text)
                }
            }
            PSRibbonGroup(title: "Inspect") {
                PSRibbonButton(title: "ERC", icon: "checkmark.shield", help: "Run electrical rule check") {
                    model.showERC()
                }
                PSRibbonButton(title: "Markers", icon: "exclamationmark.triangle",
                               help: "Show or hide ERC markers", selected: model.schematic.showIssues) {
                    model.schematic.showIssues.toggle()
                }
            }
            PSRibbonGroup(title: "Transfer") {
                PSRibbonButton(title: "Review", icon: "arrow.left.arrow.right.square",
                               help: "Review schematic → PCB changes", badge: syncBadge) {
                    model.showingSyncReview = true
                }
                PSRibbonButton(title: "Update PCB", icon: "arrow.triangle.2.circlepath",
                               enabled: model.syncPlan.hasLogicalChanges, badge: syncBadge,
                               disabledReason: "No pending schematic changes.") {
                    model.applySyncToPCB()
                }
                PSRibbonButton(title: "Open PCB", icon: AppWorkspace.pcb.icon) { model.revealEditor(.pcb) }
            }
        }
        if shell.isSectionVisible(.edit) {
            PSRibbonGroup(title: "Edit") {
                PSRibbonButton(title: "Annotate", icon: "number", help: "Annotate designators") {
                    model.annotateDesignators()
                }
                PSRibbonButton(title: "Undo", icon: "arrow.uturn.backward", enabled: model.canUndoActive,
                               disabledReason: "Nothing to undo.") { model.workspaceUndo() }
                PSRibbonButton(title: "Redo", icon: "arrow.uturn.forward", enabled: model.canRedoActive,
                               disabledReason: "Nothing to redo.") { model.workspaceRedo() }
            }
        }
        if shell.isSectionVisible(.view) {
            PSRibbonGroup(title: "View") {
                PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right", help: "Fit sheet (⌘0)") {
                    model.schematic.requestFit()
                }
                PSRibbonButton(title: "Selection", icon: "scope", enabled: !model.schematic.multiSelection.isEmpty,
                               disabledReason: "Select one or more items to zoom to.") {
                    model.schematic.requestZoomToSelection()
                }
                PSRibbonMenu(title: "View", icon: "eye") {
                    Button("Zoom In") { model.schematic.requestZoomIn() }
                    Button("Zoom Out") { model.schematic.requestZoomOut() }
                    Divider()
                    ForEach([1.27, 2.54, 5.08, 10.16], id: \.self) { step in
                        Button { model.schematic.grid = step } label: {
                            model.checkLabel(String(format: "%.2f mm", step),
                                             selected: abs(model.schematic.grid - step) < 0.001)
                        }
                    }
                    Divider()
                    Button(model.schematic.gridVisible ? "Hide Grid" : "Show Grid") { model.schematic.gridVisible.toggle() }
                    Button(model.schematic.snapEnabled ? "Disable Snap" : "Enable Snap") { model.schematic.snapEnabled.toggle() }
                }
            }
        }
        if shell.isSectionVisible(.workspace) {
            PSRibbonGroup(title: "Window") {
                PSRibbonButton(title: shell.isDetached(.schematic) ? "Attach" : "Detach",
                               icon: shell.isDetached(.schematic) ? "pip.enter" : "macwindow.on.rectangle",
                               help: shell.isDetached(.schematic) ? "Attach schematic to workspace" : "Detach schematic to its own window",
                               selected: shell.isDetached(.schematic)) {
                    model.toggleDetached(.schematic)
                }
            }
        }
    }

    private func schematicToolItem(_ title: String, icon: String, tool: SchematicTool) -> some View {
        Button {
            model.setSchematicTool(tool)
        } label: {
            model.checkLabel(title, selected: model.schematic.tool == tool)
        }
    }

    // MARK: PCB

    @ViewBuilder
    private var pcbGroups: some View {
        if shell.isSectionVisible(.commands) {
            PSRibbonGroup(title: "Place") {
                PSRibbonMenu(title: "Component", icon: "plus.square.on.square",
                             help: "Place an unplaced schematic component on the board",
                             enabled: !unplacedComponents.isEmpty,
                             disabledReason: "All schematic components are already placed on the board.") {
                    ForEach(unplacedComponents) { component in
                        Button("\(component.designator) · \(component.value)") {
                            model.revealEditor(.pcb)
                            model.beginPCBPlacement(component.id)
                        }
                    }
                }
            }
            PSRibbonGroup(title: "Route") {
                PSRibbonButton(title: "Select", icon: "cursorarrow",
                               selected: model.pcb.tool == .select) { model.setPCBTool(.select) }
                PSRibbonButton(title: "Route", icon: "point.topleft.down.to.point.bottomright.curvepath",
                               selected: model.pcb.tool == .route) { model.setPCBTool(.route) }
                PSRibbonButton(title: "Via", icon: "circle.circle",
                               selected: model.pcb.tool == .via) { model.setPCBTool(.via) }
                PSRibbonButton(title: model.pcb.autorouting ? "Routing…" : "Autoroute", icon: "wand.and.stars",
                               enabled: !model.pcb.autorouting && !model.ecad.snapshot.airwires.isEmpty,
                               disabledReason: model.pcb.autorouting
                                   ? "Autoroute is already running."
                                   : "No unrouted connections remain.") {
                    model.pcb.autoroute(store: model.ecad)
                }
                PSRibbonMenu(title: "Draw", icon: "scribble",
                             help: "Board drawing tools",
                             selected: [.pour, .outline, .keepout, .dimension].contains(model.pcb.tool)) {
                    pcbToolItem("Copper Zone", icon: "square.stack.3d.forward.dottedline", tool: .pour)
                    pcbToolItem("Board Outline", icon: "pentagon", tool: .outline)
                    pcbToolItem("Keepout", icon: "nosign", tool: .keepout)
                    pcbToolItem("Dimension", icon: "ruler", tool: .dimension)
                }
            }
            PSRibbonGroup(title: "Check") {
                PSRibbonButton(title: "DRC", icon: "exclamationmark.triangle",
                               help: "Run design rule check", badge: drcBadge) { model.showDRC() }
                PSRibbonButton(title: "Rules", icon: "ruler", help: "Design rules") {
                    model.pcb.showingRulesEditor = true
                }
                PSRibbonButton(title: "Routing", icon: "slider.horizontal.3",
                               help: "Routing settings", selected: model.pcb.hud) { model.pcb.hud.toggle() }
                PSRibbonMenu(title: String(format: "%.2f mm", model.pcb.width), icon: "lineweight",
                             help: "Track width") {
                    ForEach([0.2, 0.25, 0.3, 0.4, 0.5, 0.8, 1.0], id: \.self) { width in
                        Button { model.pcb.width = width } label: {
                            model.checkLabel(String(format: "%.2f mm", width),
                                             selected: abs(model.pcb.width - width) < 0.0001)
                        }
                    }
                }
            }
            PSRibbonGroup(title: "Transfer") {
                PSRibbonButton(title: "Review", icon: "arrow.left.arrow.right.square",
                               help: "Review schematic → PCB changes", badge: syncBadge) {
                    model.showingSyncReview = true
                }
                PSRibbonButton(title: "Update PCB", icon: "arrow.triangle.2.circlepath",
                               enabled: model.syncPlan.hasLogicalChanges, badge: syncBadge,
                               disabledReason: "No pending schematic changes.") {
                    model.applySyncToPCB()
                }
                PSRibbonButton(title: "3D PCB", icon: AppWorkspace.board3D.icon) {
                    model.openWorkspace(.board3D)
                }
            }
        }
        if shell.isSectionVisible(.edit) {
            PSRibbonGroup(title: "Edit") {
                PSRibbonButton(title: "Unroute", icon: "eraser",
                               enabled: !model.pcb.autorouting && (!model.ecad.document.traces.isEmpty || !model.ecad.document.vias.isEmpty),
                               disabledReason: model.pcb.autorouting
                                   ? "Autoroute is running. Wait for it to finish."
                                   : "There are no traces or vias to remove.") {
                    _ = model.pcb.unroute(store: model.ecad)
                }
                PSRibbonButton(title: "Delete", icon: "trash",
                               enabled: !model.pcb.effectiveSelection.isEmpty,
                               disabledReason: "Select a component, trace, via, pour, keepout or dimension first.") {
                    model.pcb.deleteSelection(store: model.ecad)
                }
                PSRibbonButton(title: "Undo", icon: "arrow.uturn.backward", enabled: model.canUndoActive,
                               disabledReason: "Nothing to undo.") { model.workspaceUndo() }
                PSRibbonButton(title: "Redo", icon: "arrow.uturn.forward", enabled: model.canRedoActive,
                               disabledReason: "Nothing to redo.") { model.workspaceRedo() }
            }
        }
        if shell.isSectionVisible(.view) {
            PSRibbonGroup(title: "View") {
                PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right", help: "Fit board (⌘0)") {
                    model.pcb.fitRequest += 1
                }
                PSRibbonButton(title: "Selection", icon: "scope", enabled: !model.pcb.effectiveSelection.isEmpty,
                               disabledReason: "Select a component or object to zoom to.") {
                    model.pcb.zoomToSelectionRequest += 1
                }
                PSRibbonMenu(title: PCBLayerNaming.name(model.pcb.layer).replacingOccurrences(of: " Copper", with: ""),
                             icon: "square.3.layers.3d", help: "Active copper layer") {
                    ForEach(model.ecad.document.board.copperLayers, id: \.self) { layer in
                        Button {
                            if model.pcb.draft == nil { model.pcb.layer = layer }
                        } label: {
                            model.checkLabel(PCBLayerNaming.name(layer), selected: model.pcb.layer == layer)
                        }
                        .disabled(model.pcb.draft != nil)
                    }
                }
                PSRibbonMenu(title: "Display", icon: "eye") {
                    Button(model.pcb.showRats ? "Hide Rat's Nest" : "Show Rat's Nest") { model.pcb.showRats.toggle() }
                    Button(model.pcb.singleLayer ? "Show All Layers" : "Single Layer View") { model.pcb.singleLayer.toggle() }
                    Button(model.pcb.gridVisible ? "Hide Grid" : "Show Grid") { model.pcb.gridVisible.toggle() }
                    Button(model.pcb.snapEnabled ? "Disable Snap" : "Enable Snap") { model.pcb.snapEnabled.toggle() }
                    Divider()
                    Button("Zoom In") { model.pcb.zoomRequest += 1 }
                    Button("Zoom Out") { model.pcb.zoomRequest -= 1 }
                }
            }
        }
        if shell.isSectionVisible(.workspace) {
            PSRibbonGroup(title: "Window") {
                PSRibbonButton(title: shell.isDetached(.pcb) ? "Attach" : "Detach",
                               icon: shell.isDetached(.pcb) ? "pip.enter" : "macwindow.on.rectangle",
                               help: shell.isDetached(.pcb) ? "Attach PCB to workspace" : "Detach PCB to its own window",
                               selected: shell.isDetached(.pcb)) {
                    model.toggleDetached(.pcb)
                }
            }
        }
    }

    private func pcbToolItem(_ title: String, icon: String, tool: ECADPCBTool) -> some View {
        Button {
            model.setPCBTool(tool)
        } label: {
            model.checkLabel(title, selected: model.pcb.tool == tool)
        }
    }

    // MARK: 3D PCB

    @ViewBuilder
    private var board3DGroups: some View {
        if shell.isSectionVisible(.view) {
            PSRibbonGroup(title: "Navigate") {
                PSRibbonButton(title: "Orbit", icon: "rotate.3d", selected: model.board3D.cameraMode == .orbit) {
                    model.board3D.setCameraMode(.orbit)
                }
                PSRibbonButton(title: "Pan", icon: "hand.draw", selected: model.board3D.cameraMode == .pan) {
                    model.board3D.setCameraMode(.pan)
                }
                PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right") { model.board3D.fit() }
                PSRibbonMenu(title: "View", icon: "cube",
                             selected: model.board3D.sectionView || model.board3D.orthographic) {
                    Button("Zoom In") { model.board3D.zoomIn() }
                    Button("Zoom Out") { model.board3D.zoomOut() }
                    Divider()
                    ForEach(ECADBoardOrientation.allCases, id: \.self) { orientation in
                        Button { model.board3D.setOrientation(orientation) } label: {
                            model.checkLabel(orientation.rawValue, selected: model.board3D.orientation == orientation)
                        }
                    }
                    Divider()
                    Button(model.board3D.orthographic ? "Use Perspective Projection" : "Use Orthographic Projection") {
                        model.board3D.orthographic.toggle()
                        model.board3D.resetRequest += 1
                    }
                    Button(model.board3D.sectionView ? "Hide Section View" : "Show Section View") {
                        model.board3D.toggleSectionView()
                    }
                    if model.board3D.sectionView {
                        ForEach([1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0], id: \.self) { height in
                            Button { model.board3D.setSectionHeight(height) } label: {
                                model.checkLabel(String(format: "Cut %.1f mm", height),
                                                 selected: abs(model.board3D.sectionHeight - height) < 0.001)
                            }
                        }
                    }
                }
            }
            PSRibbonGroup(title: "Show") {
                PSRibbonButton(title: "Copper", icon: "square.3.layers.3d", selected: model.board3D.showCopper) {
                    model.board3D.showCopper.toggle()
                }
                PSRibbonButton(title: "Components", icon: "cpu", selected: model.board3D.showComponents) {
                    model.board3D.showComponents.toggle()
                }
                PSRibbonButton(title: "Silkscreen", icon: "textformat", selected: model.board3D.showSilk) {
                    model.board3D.showSilk.toggle()
                }
            }
        }
        if shell.isSectionVisible(.commands) {
            PSRibbonGroup(title: "Mechanical") {
                PSRibbonMenu(title: model.board3D.enclosureURL == nil ? "Enclosure" : "Enclosure",
                             icon: "shippingbox",
                             selected: model.board3D.enclosureURL != nil) {
                    Button(model.board3D.enclosureURL == nil ? "Load Enclosure Model…" : "Replace Enclosure Model…") {
                        model.board3D.chooseEnclosure()
                    }
                    Button("Remove Enclosure") { model.board3D.clearEnclosure() }
                        .disabled(model.board3D.enclosureURL == nil)
                }
            }
            PSRibbonGroup(title: "Export") {
                PSRibbonButton(title: "Fabrication", icon: "shippingbox", enabled: !model.board3D.exporting,
                               disabledReason: "An export is already in progress.") {
                    model.exportManufacturingFiles(fabrication: true)
                }
                PSRibbonButton(title: "BOM", icon: "list.bullet.rectangle", enabled: !model.board3D.exporting,
                               disabledReason: "An export is already in progress.") {
                    model.exportManufacturingFiles(fabrication: false)
                }
                PSRibbonMenu(title: "3D Model", icon: "cube") {
                    Button("Export USDZ…") { model.exportBoardModel("usdz") }
                    Button("Export OBJ…") { model.exportBoardModel("obj") }
                }
            }
        }
    }

    // MARK: Simulation

    @ViewBuilder
    private var simulationGroups: some View {
        if model.canSimulate, shell.isSectionVisible(.simulation) {
            PSRibbonGroup(title: "Run") {
                simulationRunButtons
            }
        }
        if shell.isSectionVisible(.view) {
            PSRibbonGroup(title: "Observe") {
                PSRibbonButton(title: "Probe", icon: "scope",
                               help: "Toggle live probe overlay", selected: model.simulationProbeVisible) {
                    if !model.simulationProbeVisible && shell.workspace != .simulation {
                        model.openWorkspace(.simulation)
                    }
                    model.simulationProbeVisible.toggle()
                }
                PSRibbonButton(title: "Waveforms", icon: "chart.xyaxis.line") { model.showBottomTab(.waveforms) }
                PSRibbonButton(title: "Log", icon: "terminal") { model.showBottomTab(.simulation) }
                PSRibbonButton(title: "Serial", icon: "cable.connector") { model.showBottomTab(.serial) }
            }
        }
    }

    // MARK: Library

    @ViewBuilder
    private var libraryGroups: some View {
        if shell.isSectionVisible(.commands) {
            PSRibbonGroup(title: "Add") {
                PSRibbonButton(title: "New Component", icon: "plus.square") { model.editComponent() }
                PSRibbonMenu(title: "Import", icon: "tray.and.arrow.down") {
                    Button("KiCad / SnapEDA…") {
                        if let definition = model.importCAD() { model.editComponent(definition) }
                    }
                    Button("Component Package…") { model.importComponentPackage() }
                }
            }
        }
    }

    // MARK: Shared controls

    @ViewBuilder
    private var simulationRunButtons: some View {
        let runnable = model.canSimulate && model.state != "Compiling"
        PSRibbonButton(title: "Run", icon: "play.fill", enabled: runnable,
                       disabledReason: model.canSimulate ? "Wait for the current build to finish."
                                                         : model.simulationUnavailableReason) { model.run() }
        if model.state == "Paused" {
            PSRibbonButton(title: "Resume", icon: "play.fill") { model.resume() }
        } else {
            PSRibbonButton(title: "Pause", icon: "pause.fill", enabled: model.state == "Running",
                           disabledReason: "Simulation is not running.") { model.pause() }
        }
        PSRibbonButton(title: "Stop", icon: "stop.fill", enabled: model.state != "Stopped",
                       disabledReason: "Simulation is already stopped.") { model.stop() }
        PSRibbonButton(title: "Reset", icon: "arrow.counterclockwise", enabled: runnable,
                       disabledReason: model.canSimulate ? "Wait for the current build to finish."
                                                         : model.simulationUnavailableReason) {
            model.run()
        }
    }

    // MARK: Derived state

    private var unplacedComponents: [ECADComponent] {
        let unplaced = model.ecad.snapshot.unplacedComponents
        return model.ecad.components.filter { unplaced.contains($0.id) }
            .sorted { $0.designator.localizedStandardCompare($1.designator) == .orderedAscending }
    }

    private var syncBadge: String? {
        let plan = model.syncPlan
        let count = plan.componentChangeCount + plan.netChangeCount
        return count > 0 ? "\(count)" : nil
    }

    private var drcBadge: String? {
        let count = model.pcb.issues.count
        return count > 0 ? "\(count)" : nil
    }
}
