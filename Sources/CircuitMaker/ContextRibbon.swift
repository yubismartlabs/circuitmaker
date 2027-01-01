import SwiftUI
import ECADCore

// MARK: - Ribbon primitives

/// A titled group of commands in the contextual ribbon. The title sits beneath the
/// command row, mirroring the compact CAD ribbon convention.
struct PSRibbonGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 1) {
            HStack(alignment: .center, spacing: 1) {
                content()
            }
            .frame(height: 41)
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 3)
        }
        .padding(.horizontal, 6)
        .frame(height: 54)
    }
}

struct RibbonDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: PSColor.hairline))
            .frame(width: 1, height: 36)
            .padding(.horizontal, 3)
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
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 24, height: 19)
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
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 46, minHeight: 39)
            .padding(.horizontal, 4).padding(.vertical, 2)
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
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 24, height: 19)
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
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .frame(minWidth: 48, minHeight: 39)
            .padding(.horizontal, 4).padding(.vertical, 2)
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

// MARK: - Contextual ribbon

/// Workspace-specific command ribbon. Every control maps to a real Workspace or
/// editor action; groups change when the active workspace changes.
struct ContextRibbon: View {
    @ObservedObject var model: Workspace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                switch model.shell.workspace {
                case .design: designGroups
                case .schematic: schematicGroups
                case .pcb: pcbGroups
                case .board3D: board3DGroups
                case .simulation: simulationGroups
                case .library: libraryGroups
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 56)
        }
        .frame(height: 56)
        .background(Color(nsColor: PSColor.toolbar))
    }

    // MARK: Design

    @ViewBuilder
    private var designGroups: some View {
        PSRibbonGroup(title: "Firmware") {
            PSRibbonButton(title: "New File", icon: "doc.badge.plus") { model.newFile() }
            PSRibbonButton(title: "Build & Run", icon: "play.fill", enabled: model.state != "Compiling",
                           disabledReason: "Wait for the current build to finish.") {
                model.run()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Breadboard") {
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
            PSRibbonMenu(title: model.layout, icon: "rectangle.split.2x1") {
                Button("Circuit") { model.layout = "Circuit" }
                Button("Split") { model.layout = "Split" }
                Button("Code") { model.layout = "Code" }
            }
            PSRibbonButton(title: "Schematic View", icon: "square.split.2x1",
                           help: "Toggle breadboard / schematic symbol view", selected: model.schematicView) {
                model.schematicView.toggle()
            }
            PSRibbonButton(title: "Legacy PCB", icon: "square.stack.3d.up",
                           help: "Toggle the legacy PCB editor inside Electronics Design", selected: model.pcbMode) {
                model.pcbMode.toggle()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Simulation") {
            simulationRunButtons
        }
        RibbonDivider()
        PSRibbonGroup(title: "View") {
            workspaceJumpButtons
        }
    }

    // MARK: Schematic

    @ViewBuilder
    private var schematicGroups: some View {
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
            PSRibbonButton(title: "Wire", icon: "point.topleft.down.to.point.bottomright.curvepath",
                           selected: model.schematic.tool == .wire) { model.setSchematicTool(.wire) }
            PSRibbonButton(title: "Bus", icon: "line.3.horizontal",
                           selected: model.schematic.tool == .bus) { model.setSchematicTool(.bus) }
            PSRibbonButton(title: "Bus Entry", icon: "arrow.turn.down.right",
                           selected: model.schematic.tool == .entry) { model.setSchematicTool(.entry) }
            PSRibbonButton(title: "Junction", icon: "circle.hexagongrid",
                           selected: model.schematic.tool == .junction) { model.setSchematicTool(.junction) }
            PSRibbonButton(title: "Net Label", icon: "tag",
                           selected: model.schematic.tool == .label) { model.setSchematicTool(.label) }
            PSRibbonButton(title: "Power", icon: "bolt",
                           selected: model.schematic.tool == .power) { model.setSchematicTool(.power) }
            PSRibbonButton(title: "Ground", icon: "arrow.down.to.line",
                           selected: model.schematic.tool == .ground) { model.setSchematicTool(.ground) }
            PSRibbonButton(title: "Sheet Port", icon: "rectangle.portrait.and.arrow.right",
                           selected: model.schematic.tool == .port) { model.setSchematicTool(.port) }
            PSRibbonButton(title: "Sheet", icon: "doc.on.doc",
                           selected: model.schematic.tool == .sheet) { model.setSchematicTool(.sheet) }
            PSRibbonButton(title: "Text", icon: "textformat",
                           selected: model.schematic.tool == .text) { model.setSchematicTool(.text) }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Edit") {
            PSRibbonButton(title: "Annotate", icon: "number", help: "Annotate designators") {
                model.annotateDesignators()
            }
            PSRibbonButton(title: "Undo", icon: "arrow.uturn.backward", enabled: model.canUndoActive,
                           disabledReason: "Nothing to undo.") {
                model.workspaceUndo()
            }
            PSRibbonButton(title: "Redo", icon: "arrow.uturn.forward", enabled: model.canRedoActive,
                           disabledReason: "Nothing to redo.") {
                model.workspaceRedo()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Inspect") {
            PSRibbonButton(title: "ERC", icon: "checkmark.shield", help: "Run electrical rule check") {
                model.showERC()
            }
            PSRibbonButton(title: "Markers", icon: "exclamationmark.triangle",
                           help: "Show or hide ERC markers", selected: model.schematic.showIssues) {
                model.schematic.showIssues.toggle()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "View") {
            schematicViewButtons
        }
        RibbonDivider()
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
            PSRibbonButton(title: model.shell.isDetached(.schematic) ? "Attach" : "Detach",
                           icon: "macwindow.on.rectangle",
                           help: model.shell.isDetached(.schematic) ? "Attach schematic to workspace" : "Detach schematic to its own window",
                           selected: model.shell.isDetached(.schematic)) {
                model.toggleDetached(.schematic)
            }
        }
    }

    @ViewBuilder
    private var schematicViewButtons: some View {
        PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right", help: "Fit sheet (⌘0)") {
            model.schematic.requestFit()
        }
        PSRibbonButton(title: "Zoom In", icon: "plus.magnifyingglass") { model.schematic.requestZoomIn() }
        PSRibbonButton(title: "Zoom Out", icon: "minus.magnifyingglass") { model.schematic.requestZoomOut() }
        PSRibbonButton(title: "Selection", icon: "scope", enabled: !model.schematic.multiSelection.isEmpty,
                       disabledReason: "Select one or more items to zoom to.") {
            model.schematic.requestZoomToSelection()
        }
        PSRibbonMenu(title: "Grid", icon: "grid") {
            ForEach([1.27, 2.54, 5.08, 10.16], id: \.self) { step in
                Button(String(format: "%.2f mm", step)) { model.schematic.grid = step }
            }
            Divider()
            Button(model.schematic.gridVisible ? "Hide Grid" : "Show Grid") { model.schematic.gridVisible.toggle() }
            Button(model.schematic.snapEnabled ? "Disable Snap" : "Enable Snap") { model.schematic.snapEnabled.toggle() }
        }
    }

    // MARK: PCB

    @ViewBuilder
    private var pcbGroups: some View {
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
            PSRibbonButton(title: "Via", icon: "circle.circle", selected: model.pcb.tool == .via) {
                model.setPCBTool(.via)
            }
            PSRibbonButton(title: "Route", icon: "point.topleft.down.to.point.bottomright.curvepath",
                           selected: model.pcb.tool == .route) { model.setPCBTool(.route) }
            PSRibbonButton(title: model.pcb.autorouting ? "Routing…" : "Autoroute", icon: "wand.and.stars",
                           enabled: !model.pcb.autorouting && !model.ecad.snapshot.airwires.isEmpty,
                           disabledReason: model.pcb.autorouting
                               ? "Autoroute is already running."
                               : "No unrouted connections remain.") {
                model.pcb.autoroute(store: model.ecad)
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Draw") {
            PSRibbonButton(title: "Copper Zone", icon: "square.stack.3d.forward.dottedline",
                           selected: model.pcb.tool == .pour) { model.setPCBTool(.pour) }
            PSRibbonButton(title: "Board Outline", icon: "pentagon",
                           selected: model.pcb.tool == .outline) { model.setPCBTool(.outline) }
            PSRibbonButton(title: "Keepout", icon: "nosign",
                           selected: model.pcb.tool == .keepout) { model.setPCBTool(.keepout) }
            PSRibbonButton(title: "Dimension", icon: "ruler",
                           selected: model.pcb.tool == .dimension) { model.setPCBTool(.dimension) }
            PSRibbonButton(title: "Select", icon: "cursorarrow",
                           selected: model.pcb.tool == .select) { model.setPCBTool(.select) }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Rules") {
            PSRibbonButton(title: "DRC", icon: "exclamationmark.triangle",
                           help: "Run design rule check", badge: drcBadge) { model.showDRC() }
            PSRibbonButton(title: "Design Rules", icon: "ruler") { model.pcb.showingRulesEditor = true }
            PSRibbonButton(title: "Routing", icon: "slider.horizontal.3",
                           help: "Routing settings", selected: model.pcb.hud) { model.pcb.hud.toggle() }
            PSRibbonMenu(title: String(format: "%.2f mm", model.pcb.width), icon: "lineweight",
                         help: "Track width") {
                ForEach([0.2, 0.25, 0.3, 0.4, 0.5, 0.8, 1.0], id: \.self) { width in
                    Button(String(format: "%.2f mm", width)) { model.pcb.width = width }
                }
            }
        }
        RibbonDivider()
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
                           disabledReason: "Nothing to undo.") {
                model.workspaceUndo()
            }
            PSRibbonButton(title: "Redo", icon: "arrow.uturn.forward", enabled: model.canRedoActive,
                           disabledReason: "Nothing to redo.") {
                model.workspaceRedo()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "View") {
            pcbViewButtons
        }
        RibbonDivider()
        PSRibbonGroup(title: "Transfer") {
            PSRibbonButton(title: "Review", icon: "arrow.left.arrow.right.square",
                           help: "Review schematic → PCB changes", badge: syncBadge) {
                model.showingSyncReview = true
            }
            PSRibbonButton(title: "Update from Schematic", icon: "arrow.triangle.2.circlepath",
                           enabled: model.syncPlan.hasLogicalChanges, badge: syncBadge,
                           disabledReason: "No pending schematic changes.") {
                model.applySyncToPCB()
            }
            PSRibbonButton(title: "Open 3D", icon: AppWorkspace.board3D.icon) {
                model.shell.selectWorkspace(.board3D)
            }
            PSRibbonButton(title: model.shell.isDetached(.pcb) ? "Attach" : "Detach",
                           icon: "macwindow.on.rectangle",
                           help: model.shell.isDetached(.pcb) ? "Attach PCB to workspace" : "Detach PCB to its own window",
                           selected: model.shell.isDetached(.pcb)) {
                model.toggleDetached(.pcb)
            }
        }
    }

    @ViewBuilder
    private var pcbViewButtons: some View {
        PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right", help: "Fit board (⌘0)") {
            model.pcb.fitRequest += 1
        }
        PSRibbonButton(title: "Zoom In", icon: "plus.magnifyingglass") { model.pcb.zoomRequest += 1 }
        PSRibbonButton(title: "Zoom Out", icon: "minus.magnifyingglass") { model.pcb.zoomRequest -= 1 }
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
                    if model.pcb.layer == layer {
                        Label(PCBLayerNaming.name(layer), systemImage: "checkmark")
                    } else {
                        Text(PCBLayerNaming.name(layer))
                    }
                }
                .disabled(model.pcb.draft != nil)
            }
        }
        PSRibbonMenu(title: "Display", icon: "eye") {
            Button(model.pcb.showRats ? "Hide Rat's Nest" : "Show Rat's Nest") { model.pcb.showRats.toggle() }
            Button(model.pcb.singleLayer ? "Show All Layers" : "Single Layer View") { model.pcb.singleLayer.toggle() }
            Button(model.pcb.gridVisible ? "Hide Grid" : "Show Grid") { model.pcb.gridVisible.toggle() }
            Button(model.pcb.snapEnabled ? "Disable Snap" : "Enable Snap") { model.pcb.snapEnabled.toggle() }
        }
    }

    // MARK: 3D PCB

    @ViewBuilder
    private var board3DGroups: some View {
        PSRibbonGroup(title: "Navigate") {
            PSRibbonButton(title: "Orbit", icon: "rotate.3d", selected: model.board3D.cameraMode == .orbit) {
                model.board3D.setCameraMode(.orbit)
            }
            PSRibbonButton(title: "Pan", icon: "hand.draw", selected: model.board3D.cameraMode == .pan) {
                model.board3D.setCameraMode(.pan)
            }
            PSRibbonButton(title: "Zoom In", icon: "plus.magnifyingglass") { model.board3D.zoomIn() }
            PSRibbonButton(title: "Zoom Out", icon: "minus.magnifyingglass") { model.board3D.zoomOut() }
            PSRibbonButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right") { model.board3D.fit() }
        }
        RibbonDivider()
        PSRibbonGroup(title: "View") {
            PSRibbonMenu(title: "Orientation", icon: "cube") {
                ForEach(ECADBoardOrientation.allCases, id: \.self) { orientation in
                    Button(orientation.rawValue) { model.board3D.setOrientation(orientation) }
                }
                Divider()
                Button(model.board3D.orthographic ? "Perspective Projection" : "Orthographic Projection") {
                    model.board3D.orthographic.toggle()
                    model.board3D.resetRequest += 1
                }
            }
            PSRibbonButton(title: "Section", icon: "square.split.1x2", selected: model.board3D.sectionView) {
                model.board3D.toggleSectionView()
            }
            PSRibbonMenu(title: String(format: "Cut %.1f mm", model.board3D.sectionHeight), icon: "ruler",
                         help: "Section cut height", enabled: model.board3D.sectionView,
                         disabledReason: "Turn on Section view to adjust the cut height.") {
                ForEach([1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 12.0], id: \.self) { height in
                    Button(String(format: "%.1f mm", height)) { model.board3D.setSectionHeight(height) }
                }
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Visibility") {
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
        RibbonDivider()
        PSRibbonGroup(title: "Mechanical") {
            if model.board3D.enclosureURL != nil {
                PSRibbonButton(title: "Replace", icon: "shippingbox", help: "Replace enclosure model…") {
                    model.board3D.chooseEnclosure()
                }
                PSRibbonButton(title: "Remove", icon: "trash", help: "Remove enclosure") {
                    model.board3D.clearEnclosure()
                }
            } else {
                PSRibbonButton(title: "Enclosure", icon: "shippingbox", help: "Load an enclosure model…") {
                    model.board3D.chooseEnclosure()
                }
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Export") {
            PSRibbonButton(title: "Fabrication", icon: "shippingbox", enabled: !model.board3D.exporting,
                           disabledReason: "An export is already in progress.") {
                model.exportManufacturingFiles(fabrication: true)
            }
            PSRibbonButton(title: "BOM", icon: "list.bullet.rectangle", enabled: !model.board3D.exporting,
                           disabledReason: "An export is already in progress.") {
                model.exportManufacturingFiles(fabrication: false)
            }
            PSRibbonButton(title: "USDZ", icon: "cube") { model.exportBoardModel("usdz") }
            PSRibbonButton(title: "OBJ", icon: "cube.transparent") { model.exportBoardModel("obj") }
        }
    }

    // MARK: Simulation

    @ViewBuilder
    private var simulationGroups: some View {
        PSRibbonGroup(title: "Run") {
            simulationRunButtons
        }
        RibbonDivider()
        PSRibbonGroup(title: "Observe") {
            PSRibbonButton(title: "Probe", icon: "scope",
                           help: "Toggle live probe overlay", selected: model.simulationProbeVisible) {
                if !model.simulationProbeVisible && model.shell.workspace != .simulation {
                    model.shell.selectWorkspace(.simulation)
                }
                model.simulationProbeVisible.toggle()
            }
            PSRibbonButton(title: "Waveforms", icon: "chart.xyaxis.line") { model.showBottomTab(.waveforms) }
            PSRibbonButton(title: "Sim Log", icon: "terminal") { model.showBottomTab(.simulation) }
            PSRibbonButton(title: "Serial", icon: "cable.connector") { model.showBottomTab(.serial) }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Design") {
            PSRibbonButton(title: "Open Schematic", icon: AppWorkspace.schematic.icon) {
                model.revealEditor(.schematic)
            }
            PSRibbonButton(title: "Check", icon: "checkmark.shield") { model.showERC() }
        }
    }

    // MARK: Library

    @ViewBuilder
    private var libraryGroups: some View {
        PSRibbonGroup(title: "Add") {
            PSRibbonButton(title: "New Component", icon: "plus.square") { model.editComponent() }
            PSRibbonButton(title: "KiCad / SnapEDA", icon: "tray.and.arrow.down",
                           help: "Import a KiCad symbol library or SnapEDA export…") {
                if let definition = model.importCAD() { model.editComponent(definition) }
            }
            PSRibbonButton(title: "Package", icon: "shippingbox",
                           help: "Import a CircuitMaker component package…") {
                model.importComponentPackage()
            }
        }
        RibbonDivider()
        PSRibbonGroup(title: "Library") {
            PSRibbonButton(title: "Project", icon: AppWorkspace.design.icon,
                           help: "Return to Electronics Design") {
                model.shell.selectWorkspace(.design)
            }
            PSRibbonButton(title: "Place on Schematic", icon: AppWorkspace.schematic.icon,
                           help: "Open Schematic to place library parts") {
                model.shell.selectWorkspace(.schematic)
            }
        }
    }

    // MARK: Shared controls

    @ViewBuilder
    private var simulationRunButtons: some View {
        PSRibbonButton(title: "Run", icon: "play.fill", enabled: model.state != "Compiling",
                       disabledReason: "Wait for the current build to finish.") { model.run() }
        if model.state == "Paused" {
            PSRibbonButton(title: "Resume", icon: "play.fill") { model.resume() }
        } else {
            PSRibbonButton(title: "Pause", icon: "pause.fill", enabled: model.state == "Running",
                           disabledReason: "Simulation is not running.") { model.pause() }
        }
        PSRibbonButton(title: "Stop", icon: "stop.fill", enabled: model.state != "Stopped",
                       disabledReason: "Simulation is already stopped.") { model.stop() }
        PSRibbonButton(title: "Reset", icon: "arrow.counterclockwise", enabled: model.state != "Compiling",
                       disabledReason: "Wait for the current build to finish.") {
            model.run()
        }
    }

    @ViewBuilder
    private var workspaceJumpButtons: some View {
        PSRibbonButton(title: "Schematic", icon: AppWorkspace.schematic.icon) { model.revealEditor(.schematic) }
        PSRibbonButton(title: "PCB", icon: AppWorkspace.pcb.icon) { model.revealEditor(.pcb) }
        PSRibbonButton(title: "3D PCB", icon: AppWorkspace.board3D.icon) { model.shell.selectWorkspace(.board3D) }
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
