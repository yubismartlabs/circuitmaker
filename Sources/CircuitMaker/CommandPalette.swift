import SwiftUI

// MARK: - Command model

struct ShellCommand: Identifiable {
    let id: String
    let title: String
    let category: String
    let icon: String
    var shortcut: String? = nil
    var enabled = true
    let action: () -> Void
}

@MainActor
func buildCommands(model: Workspace) -> [ShellCommand] {
    let shell = model.shell
    var commands: [ShellCommand] = []

    // Workspaces (⌘1–⌘5 match the workspace switcher)
    for (index, workspace) in AppWorkspace.primaryWorkspaces.enumerated() {
        commands.append(ShellCommand(
            id: "workspace.\(workspace.rawValue)",
            title: "Go to \(workspace.title) Workspace",
            category: "Workspace",
            icon: workspace.icon,
            shortcut: "⌘\(index + 1)"
        ) {
            switch workspace {
            case .schematic, .pcb: model.revealEditor(workspace)
            default: model.shell.selectWorkspace(workspace)
            }
        })
    }
    commands.append(ShellCommand(id: "workspace.library", title: "Go to Library Workspace",
                                 category: "Workspace", icon: AppWorkspace.library.icon) {
        model.showLibraryDocument()
    })

    // Documents and shell
    commands.append(ShellCommand(id: "shell.ribbon", title: shell.ribbonVisible ? "Hide Ribbon" : "Show Ribbon",
                                 category: "View", icon: "rectangle.topthird.inset.filled") {
        shell.toggleRibbon()
    })
    commands.append(ShellCommand(id: "document.close",
                                 title: "Close Active Document Tab",
                                 category: "Document", icon: "xmark.square",
                                 enabled: shell.canCloseDocument(shell.activeDocument)) {
        shell.closeDocument(shell.activeDocument)
    })
    let documentCommands: [(DesignDocumentKind, String, String)] = [
        (.project, "Open Project Workspace", AppWorkspace.design.icon),
        (.schematic, "Open Schematic Tab", AppWorkspace.schematic.icon),
        (.pcb, "Open PCB Layout Tab", AppWorkspace.pcb.icon),
        (.board3D, "Open 3D PCB Tab", AppWorkspace.board3D.icon),
        (.simulation, "Open Simulation Tab", AppWorkspace.simulation.icon),
        (.library, "Open Library Document", AppWorkspace.library.icon)
    ]
    for (document, title, icon) in documentCommands {
        commands.append(ShellCommand(id: "document.\(document.rawValue)", title: title,
                                     category: "Document", icon: icon) {
            openDocument(document, model: model)
        })
    }

    // Project
    commands.append(ShellCommand(id: "project.blank", title: "New Blank Project", category: "Project",
                                 icon: "plus.square") { model.newBlank() })
    for example in Example.allCases {
        commands.append(ShellCommand(id: "project.example.\(example.id)", title: "New \(example.rawValue) Project",
                                     category: "Project", icon: "doc.badge.plus") { model.new(example) })
    }
    commands.append(ShellCommand(id: "project.open", title: "Open Sketch Folder…", category: "Project",
                                 icon: "folder", shortcut: "⌘O") { model.open() })
    commands.append(ShellCommand(id: "project.save", title: "Save Project", category: "Project",
                                 icon: "square.and.arrow.down", shortcut: "⌘S") { model.save() })
    commands.append(ShellCommand(id: "project.newFile", title: "New Source File…", category: "Project",
                                 icon: "doc.badge.plus") { model.newFile() })
    commands.append(ShellCommand(id: "project.builder", title: "Open Component Builder…", category: "Project",
                                 icon: "square.stack.3d.up") { model.editComponent() })
    commands.append(ShellCommand(id: "project.importCAD", title: "Import KiCad or SnapEDA…", category: "Project",
                                 icon: "tray.and.arrow.down") {
        if let definition = model.importCAD() { model.editComponent(definition) }
    })
    commands.append(ShellCommand(id: "project.importPackage", title: "Import Component Package…", category: "Project",
                                 icon: "shippingbox") { model.importComponentPackage() })

    // Simulation
    commands.append(ShellCommand(id: "sim.run", title: "Run Simulation", category: "Simulation", icon: "play.fill",
                                 shortcut: "⇧⌘R", enabled: model.state != "Compiling") { model.run() })
    commands.append(ShellCommand(id: "sim.pause", title: "Pause Simulation", category: "Simulation", icon: "pause.fill",
                                 enabled: model.state == "Running") { model.pause() })
    commands.append(ShellCommand(id: "sim.resume", title: "Resume Simulation", category: "Simulation", icon: "play.fill",
                                 enabled: model.state == "Paused") { model.resume() })
    commands.append(ShellCommand(id: "sim.stop", title: "Stop Simulation", category: "Simulation", icon: "stop.fill",
                                 enabled: model.state != "Stopped") { model.stop() })
    commands.append(ShellCommand(id: "sim.reset", title: "Reset Simulation", category: "Simulation",
                                 icon: "arrow.counterclockwise") { model.run() })
    commands.append(ShellCommand(id: "sim.probe", title: model.simulationProbeVisible ? "Hide Live Probe Overlay" : "Show Live Probe Overlay",
                                 category: "Simulation", icon: "scope",
                                 enabled: !model.simulationProbeVisible || shell.workspace == .simulation) {
        if !model.simulationProbeVisible && shell.workspace != .simulation {
            shell.selectWorkspace(.simulation)
        }
        model.simulationProbeVisible.toggle()
    })
    commands.append(ShellCommand(id: "sim.waveforms", title: "Show Waveforms", category: "Simulation",
                                 icon: "chart.xyaxis.line") { model.showBottomTab(.waveforms) })
    commands.append(ShellCommand(id: "sim.log", title: "Show Simulation Log", category: "Simulation",
                                 icon: "terminal") { model.showBottomTab(.simulation) })
    commands.append(ShellCommand(id: "sim.serial", title: "Show Serial Monitor", category: "Simulation",
                                 icon: "cable.connector") { model.showBottomTab(.serial) })

    // Panels
    commands.append(ShellCommand(id: "panel.left", title: "Toggle Browser Panel", category: "Panels",
                                 icon: PanelKind.left.icon) { shell.togglePanel(.left) })
    commands.append(ShellCommand(id: "panel.right", title: "Toggle Inspector Panel", category: "Panels",
                                 icon: PanelKind.right.icon) { shell.togglePanel(.right) })
    commands.append(ShellCommand(id: "panel.bottom", title: "Toggle Output Panel", category: "Panels",
                                 icon: PanelKind.bottom.icon) { shell.togglePanel(.bottom) })
    commands.append(ShellCommand(id: "panel.toolbar.reset", title: "Reset Toolbar Sections", category: "Panels",
                                 icon: "slider.horizontal.3") { shell.resetToolbar() })

    // Schematic
    let schematicTools: [(SchematicTool, String, String)] = [
        (.select, "Select Tool", "cursorarrow"),
        (.wire, "Wire Tool", "point.topleft.down.to.point.bottomright.curvepath"),
        (.bus, "Place Bus", "line.3.horizontal"),
        (.entry, "Place Bus Entry", "arrow.turn.down.right"),
        (.junction, "Place Junction", "circle.hexagongrid"),
        (.label, "Net Label Tool", "tag"),
        (.power, "Place Power Port", "bolt"),
        (.ground, "Place Ground", "arrow.down.to.line"),
        (.port, "Place Sheet Port", "rectangle.portrait.and.arrow.right"),
        (.sheet, "Place Sheet Symbol", "doc.on.doc"),
        (.text, "Place Text Note", "textformat")
    ]
    for (tool, title, icon) in schematicTools {
        commands.append(ShellCommand(id: "schematic.tool.\(tool.rawValue)", title: "Schematic: \(title)",
                                     category: "Schematic", icon: icon, enabled: shell.workspace == .schematic) {
            model.setSchematicTool(tool)
        })
    }
    commands.append(ShellCommand(id: "schematic.annotate", title: "Schematic: Annotate Designators",
                                 category: "Schematic", icon: "number", enabled: shell.workspace == .schematic) {
        model.annotateDesignators()
    })
    commands.append(ShellCommand(id: "schematic.fit", title: "Schematic: Fit Sheet", category: "Schematic",
                                 icon: "arrow.up.left.and.arrow.down.right", shortcut: "⌘0",
                                 enabled: shell.workspace == .schematic) { model.schematic.requestFit() })
    commands.append(ShellCommand(id: "schematic.zoomSelection", title: "Schematic: Zoom to Selection",
                                 category: "Schematic", icon: "scope",
                                 enabled: shell.workspace == .schematic && !model.schematic.multiSelection.isEmpty) {
        model.schematic.requestZoomToSelection()
    })
    commands.append(ShellCommand(id: "schematic.erc", title: "Schematic: Run Electrical Rule Check",
                                 category: "Schematic", icon: "checkmark.shield", enabled: shell.workspace == .schematic) {
        model.showERC()
    })
    commands.append(ShellCommand(id: "schematic.ercMarkers", title: "Schematic: Toggle ERC Markers",
                                 category: "Schematic", icon: "exclamationmark.triangle", enabled: shell.workspace == .schematic) {
        model.schematic.showIssues.toggle()
    })
    commands.append(ShellCommand(id: "schematic.reviewSync", title: "Schematic: Review Schematic → PCB Changes…",
                                 category: "Schematic", icon: "arrow.left.arrow.right.square",
                                 enabled: shell.workspace == .schematic || shell.workspace == .pcb) {
        model.showingSyncReview = true
    })
    commands.append(ShellCommand(id: "schematic.updatePCB", title: "Schematic: Update PCB from Schematic",
                                 category: "Schematic", icon: "arrow.triangle.2.circlepath",
                                 enabled: model.syncPlan.hasLogicalChanges) {
        model.applySyncToPCB()
    })
    commands.append(ShellCommand(id: "schematic.importCircuit", title: "Schematic: Import Current Circuit",
                                 category: "Schematic", icon: "square.and.arrow.down") {
        model.importCurrentCircuitIntoECAD()
    })
    commands.append(ShellCommand(id: "schematic.detach",
                                 title: shell.isDetached(.schematic) ? "Schematic: Attach to Workspace" : "Schematic: Detach to Window",
                                 category: "Schematic", icon: "macwindow.on.rectangle") {
        model.toggleDetached(.schematic)
    })

    // PCB Layout
    let pcbTools: [(ECADPCBTool, String, String)] = [
        (.select, "Select Tool", "cursorarrow"),
        (.route, "Route Tool", "point.topleft.down.to.point.bottomright.curvepath"),
        (.via, "Place Via", "circle.circle"),
        (.pour, "Pour Copper", "square.stack.3d.forward.dottedline"),
        (.outline, "Draw Board Outline", "pentagon"),
        (.keepout, "Draw Keepout", "nosign"),
        (.dimension, "Place Dimension", "ruler")
    ]
    for (tool, title, icon) in pcbTools {
        commands.append(ShellCommand(id: "pcb.tool.\(tool.rawValue)", title: "PCB: \(title)", category: "PCB Layout",
                                     icon: icon, enabled: shell.workspace == .pcb) {
            model.setPCBTool(tool)
        })
    }
    let airwires = model.ecad.snapshot.airwires.count
    let copper = model.ecad.document.traces.count + model.ecad.document.vias.count
    commands.append(ShellCommand(id: "pcb.autoroute", title: "PCB: Autoroute Board", category: "PCB Layout",
                                 icon: "wand.and.stars",
                                 enabled: shell.workspace == .pcb && !model.pcb.autorouting && airwires > 0) {
        model.pcb.autoroute(store: model.ecad)
    })
    commands.append(ShellCommand(id: "pcb.unroute", title: "PCB: Remove Routing", category: "PCB Layout",
                                 icon: "eraser",
                                 enabled: shell.workspace == .pcb && !model.pcb.autorouting && copper > 0) {
        _ = model.pcb.unroute(store: model.ecad)
    })
    commands.append(ShellCommand(id: "pcb.drc", title: "PCB: Run Design Rule Check", category: "PCB Layout",
                                 icon: "exclamationmark.triangle", enabled: shell.workspace == .pcb) {
        model.showDRC()
    })
    commands.append(ShellCommand(id: "pcb.delete", title: "PCB: Delete Selection", category: "PCB Layout",
                                 icon: "trash",
                                 enabled: shell.workspace == .pcb && !model.pcb.effectiveSelection.isEmpty) {
        model.pcb.deleteSelection(store: model.ecad)
    })
    commands.append(ShellCommand(id: "pcb.settings", title: "PCB: Routing Settings", category: "PCB Layout",
                                 icon: "slider.horizontal.3", enabled: shell.workspace == .pcb) {
        model.pcb.hud.toggle()
    })
    commands.append(ShellCommand(id: "pcb.rules", title: "PCB: Design Rules…", category: "PCB Layout",
                                 icon: "ruler", enabled: shell.workspace == .pcb) {
        model.pcb.showingRulesEditor = true
    })
    commands.append(ShellCommand(id: "pcb.singleLayer", title: "PCB: Toggle Single Layer View", category: "PCB Layout",
                                 icon: "square.stack", shortcut: "⇧⌘S", enabled: shell.workspace == .pcb) {
        model.pcb.singleLayer.toggle()
    })
    commands.append(ShellCommand(id: "pcb.ratsnest", title: "PCB: Toggle Rat's Nest", category: "PCB Layout",
                                 icon: "point.3.connected.trianglepath.dotted", enabled: shell.workspace == .pcb) {
        model.pcb.showRats.toggle()
    })
    commands.append(ShellCommand(id: "pcb.snap", title: "PCB: Toggle Snap to Grid", category: "PCB Layout",
                                 icon: "circle.grid.cross", enabled: shell.workspace == .pcb) {
        model.pcb.snapEnabled.toggle()
    })
    commands.append(ShellCommand(id: "pcb.fit", title: "PCB: Fit Board", category: "PCB Layout",
                                 icon: "arrow.up.left.and.arrow.down.right", shortcut: "⌘0",
                                 enabled: shell.workspace == .pcb) { model.pcb.fitRequest += 1 })
    commands.append(ShellCommand(id: "pcb.zoomSelection", title: "PCB: Zoom to Selection", category: "PCB Layout",
                                 icon: "scope",
                                 enabled: shell.workspace == .pcb && !model.pcb.effectiveSelection.isEmpty) {
        model.pcb.zoomToSelectionRequest += 1
    })
    commands.append(ShellCommand(id: "pcb.open3D", title: "PCB: Open 3D PCB", category: "PCB Layout",
                                 icon: AppWorkspace.board3D.icon, enabled: shell.workspace == .pcb) {
        shell.selectWorkspace(.board3D)
    })
    commands.append(ShellCommand(id: "pcb.detach",
                                 title: shell.isDetached(.pcb) ? "PCB: Attach to Workspace" : "PCB: Detach to Window",
                                 category: "PCB Layout", icon: "macwindow.on.rectangle") {
        model.toggleDetached(.pcb)
    })

    // Design
    commands.append(ShellCommand(id: "design.check", title: "Design: Check Schematic", category: "Design",
                                 icon: "checkmark.shield", enabled: shell.workspace == .design) {
        model.checkSchematic()
    })
    commands.append(ShellCommand(id: "design.view", title: "Design: Toggle Breadboard / Schematic View",
                                 category: "Design", icon: "square.split.2x1", enabled: shell.workspace == .design) {
        model.schematicView.toggle()
    })
    commands.append(ShellCommand(id: "design.layout.circuit", title: "Design: Circuit Layout", category: "Design",
                                 icon: "square", enabled: shell.workspace == .design) { model.layout = "Circuit" })
    commands.append(ShellCommand(id: "design.layout.split", title: "Design: Split Layout", category: "Design",
                                 icon: "rectangle.split.2x1", enabled: shell.workspace == .design) {
        model.layout = "Split"
    })
    commands.append(ShellCommand(id: "design.layout.code", title: "Design: Code Layout", category: "Design",
                                 icon: "chevron.left.forwardslash.chevron.right",
                                 enabled: shell.workspace == .design) { model.layout = "Code" })
    commands.append(ShellCommand(id: "design.legacyPCB", title: "Design: Toggle Legacy PCB Editor",
                                 category: "Design", icon: "square.stack.3d.up", enabled: shell.workspace == .design) {
        model.pcbMode.toggle()
    })

    // 3D Board
    commands.append(ShellCommand(id: "board3d.orbit", title: "3D: Orbit Camera", category: "3D Board",
                                 icon: "rotate.3d",
                                 enabled: shell.workspace == .board3D && model.board3D.cameraMode != .orbit) {
        model.board3D.setCameraMode(.orbit)
    })
    commands.append(ShellCommand(id: "board3d.pan", title: "3D: Pan Camera", category: "3D Board",
                                 icon: "hand.draw",
                                 enabled: shell.workspace == .board3D && model.board3D.cameraMode != .pan) {
        model.board3D.setCameraMode(.pan)
    })
    commands.append(ShellCommand(id: "board3d.zoomIn", title: "3D: Zoom In", category: "3D Board",
                                 icon: "plus.magnifyingglass", enabled: shell.workspace == .board3D) {
        model.board3D.zoomIn()
    })
    commands.append(ShellCommand(id: "board3d.zoomOut", title: "3D: Zoom Out", category: "3D Board",
                                 icon: "minus.magnifyingglass", enabled: shell.workspace == .board3D) {
        model.board3D.zoomOut()
    })
    commands.append(ShellCommand(id: "board3d.fit", title: "3D: Fit Board", category: "3D Board",
                                 icon: "arrow.up.left.and.arrow.down.right", enabled: shell.workspace == .board3D) {
        model.board3D.fit()
    })
    commands.append(ShellCommand(id: "board3d.section", title: model.board3D.sectionView ? "3D: Hide Section View" : "3D: Show Section View",
                                 category: "3D Board", icon: "square.split.1x2", enabled: shell.workspace == .board3D) {
        model.board3D.toggleSectionView()
    })
    for orientation in ECADBoardOrientation.allCases {
        commands.append(ShellCommand(id: "board3d.orientation.\(orientation.rawValue)", title: "3D: \(orientation.rawValue) View",
                                     category: "3D Board", icon: "cube", enabled: shell.workspace == .board3D) {
            model.board3D.setOrientation(orientation)
        })
    }
    commands.append(ShellCommand(id: "board3d.projection", title: model.board3D.orthographic ? "3D: Perspective Projection" : "3D: Orthographic Projection",
                                 category: "3D Board", icon: "cube.transparent", enabled: shell.workspace == .board3D) {
        model.board3D.orthographic.toggle()
        model.board3D.resetRequest += 1
    })
    commands.append(ShellCommand(id: "board3d.copper", title: "3D: Toggle Copper Visibility", category: "3D Board",
                                 icon: "square.3.layers.3d", enabled: shell.workspace == .board3D) {
        model.board3D.showCopper.toggle()
    })
    commands.append(ShellCommand(id: "board3d.components", title: "3D: Toggle Component Visibility", category: "3D Board",
                                 icon: "cpu", enabled: shell.workspace == .board3D) {
        model.board3D.showComponents.toggle()
    })
    commands.append(ShellCommand(id: "board3d.silk", title: "3D: Toggle Silkscreen Visibility", category: "3D Board",
                                 icon: "textformat", enabled: shell.workspace == .board3D) {
        model.board3D.showSilk.toggle()
    })
    commands.append(ShellCommand(id: "board3d.enclosure", title: "3D: Choose Enclosure Model…", category: "3D Board",
                                 icon: "shippingbox", enabled: shell.workspace == .board3D && model.board3D.graph != nil) {
        model.board3D.chooseEnclosure()
    })
    commands.append(ShellCommand(id: "board3d.clearEnclosure", title: "3D: Remove Enclosure", category: "3D Board",
                                 icon: "trash", enabled: shell.workspace == .board3D && model.board3D.enclosureURL != nil) {
        model.board3D.clearEnclosure()
    })

    // Manufacturing exports
    commands.append(ShellCommand(id: "manufacturing.fabrication", title: "Manufacturing: Export Fabrication Files…",
                                 category: "Manufacturing", icon: "shippingbox",
                                 enabled: !model.board3D.exporting) {
        model.exportManufacturingFiles(fabrication: true)
    })
    commands.append(ShellCommand(id: "manufacturing.bom", title: "Manufacturing: Export BOM…",
                                 category: "Manufacturing", icon: "list.bullet.rectangle",
                                 enabled: !model.board3D.exporting) {
        model.exportManufacturingFiles(fabrication: false)
    })
    commands.append(ShellCommand(id: "manufacturing.usdz", title: "Manufacturing: Export 3D Model (USDZ)…",
                                 category: "Manufacturing", icon: "cube") {
        model.exportBoardModel("usdz")
    })
    commands.append(ShellCommand(id: "manufacturing.obj", title: "Manufacturing: Export 3D Model (OBJ)…",
                                 category: "Manufacturing", icon: "cube.transparent") {
        model.exportBoardModel("obj")
    })

    // Library
    commands.append(ShellCommand(id: "library.open", title: "Library: Open Library Document", category: "Library",
                                 icon: "books.vertical") { model.showLibraryDocument() })
    commands.append(ShellCommand(id: "library.new", title: "Library: New Component…", category: "Library",
                                 icon: "plus.square") { model.editComponent() })
    commands.append(ShellCommand(id: "library.importCAD", title: "Library: Import KiCad / SnapEDA…", category: "Library",
                                 icon: "tray.and.arrow.down") {
        if let definition = model.importCAD() { model.editComponent(definition) }
    })
    commands.append(ShellCommand(id: "library.importPackage", title: "Library: Import Component Package…", category: "Library",
                                 icon: "shippingbox") { model.importComponentPackage() })

    return commands
}

@MainActor
private func openDocument(_ document: DesignDocumentKind, model: Workspace) {
    switch document.workspace {
    case .schematic, .pcb: model.revealEditor(document.workspace)
    default: model.shell.openDocument(document)
    }
}

// MARK: - Overlay

struct CommandPaletteOverlay: View {
    @ObservedObject var model: Workspace
    @State private var query = ""
    @State private var highlighted = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        let commands = filtered(buildCommands(model: model))
        let active = commands.isEmpty ? -1 : min(max(highlighted, 0), commands.count - 1)
        ZStack(alignment: .top) {
            Color.black.opacity(0.18)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.shell.paletteVisible = false }
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                    TextField("Type a command…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .focused($searchFocused)
                        .onSubmit { runSelected(commands, active: active) }
                        .onKeyPress(.downArrow) { move(1, count: commands.count); return .handled }
                        .onKeyPress(.upArrow) { move(-1, count: commands.count); return .handled }
                        .onKeyPress(.escape) { model.shell.paletteVisible = false; return .handled }
                    Text("⌘K")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 14).frame(height: 46)
                PSHairline()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            if commands.isEmpty {
                                PSEmptyState(icon: "magnifyingglass", title: "No matching commands",
                                             message: "Try a workspace, tool, or panel name.")
                                    .padding(.vertical, 16)
                            } else {
                                ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                                    CommandPaletteRow(command: command, highlighted: index == active) {
                                        run(command)
                                    }
                                    .id(command.id)
                                    .onHover { inside in
                                        if inside, active != index { highlighted = index }
                                    }
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: active) { _, newValue in
                        guard newValue >= 0, newValue < commands.count else { return }
                        proxy.scrollTo(commands[newValue].id, anchor: .center)
                    }
                }
                PSHairline()
                HStack(spacing: 12) {
                    hint("↑↓", "Navigate")
                    hint("↵", "Run")
                    hint("esc", "Close")
                    Spacer()
                    Text("\(commands.count) command\(commands.count == 1 ? "" : "s")")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12).frame(height: 26)
                .background(Color(nsColor: PSColor.toolbar))
            }
            .frame(width: 580)
            .background(Color(nsColor: PSColor.panel))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.28), radius: 26, x: 0, y: 12)
            .padding(.top, 84)
        }
        .onAppear { searchFocused = true }
        .onChange(of: query) { _, _ in highlighted = 0 }
        .onExitCommand { model.shell.paletteVisible = false }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key).font(.system(size: 9.5, weight: .medium, design: .rounded))
                .padding(.horizontal, 4).padding(.vertical, 1.5)
                .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func move(_ delta: Int, count: Int) {
        guard count > 0 else { return }
        highlighted = (min(max(highlighted, 0), count - 1) + delta + count) % count
    }

    private func runSelected(_ commands: [ShellCommand], active: Int) {
        guard active >= 0, active < commands.count else { return }
        run(commands[active])
    }

    private func run(_ command: ShellCommand) {
        guard command.enabled else { return }
        model.shell.paletteVisible = false
        DispatchQueue.main.async { command.action() }
    }

    private func filtered(_ commands: [ShellCommand]) -> [ShellCommand] {
        let tokens: [String] = query.lowercased().split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return commands }
        var scored: [(command: ShellCommand, score: Int)] = []
        scored.reserveCapacity(commands.count)
        for command in commands {
            if let value = score(command, tokens: tokens) {
                scored.append((command, value))
            }
        }
        scored.sort { a, b in
            a.score == b.score ? a.command.title < b.command.title : a.score < b.score
        }
        return scored.map { $0.command }
    }

    private func score(_ command: ShellCommand, tokens: [String]) -> Int? {
        let title = command.title.lowercased()
        let haystack = title + " " + command.category.lowercased()
        var total = 0
        for token in tokens {
            guard let range = haystack.range(of: token) else { return nil }
            if title.hasPrefix(token) {
                total += 0
            } else if title.contains(token) {
                total += 2
            } else {
                let offset = haystack.distance(from: haystack.startIndex, to: range.lowerBound)
                total += 8 + offset
            }
        }
        return total
    }
}

private struct CommandPaletteRow: View {
    let command: ShellCommand
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: command.icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
                    .frame(width: 18)
                Text(command.title)
                    .font(.system(size: 12, weight: highlighted ? .medium : .regular))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(command.category)
                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                if let shortcut = command.shortcut {
                    Text(shortcut)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1.5)
                        .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
                }
            }
            .padding(.horizontal, 9).frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(command.enabled ? (highlighted ? Color.primary : Color.primary.opacity(0.88)) : Color.secondary.opacity(0.45))
            .background(highlighted ? Color.accentColor.opacity(0.16) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!command.enabled)
    }
}
