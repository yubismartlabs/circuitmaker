import AppKit
import SwiftUI
import ECADCore

// MARK: - Context bar

struct PCBContextBar: View {
    @ObservedObject var model: Workspace
    private var board: ECADBoard { model.ecad.document.board }
    private var airwireCount: Int { model.ecad.snapshot.airwires.count }
    private var routedCopperCount: Int { model.ecad.document.traces.count + model.ecad.document.vias.count }

    var body: some View {
        @Bindable var session = model.pcb
        PSContextBar {
                PSSectionTitle(title: "Tools").fixedSize()
                PSLabelButton(title: "Select", icon: "cursorarrow", selected: session.tool == .select) { setTool(.select) }
                PSLabelButton(title: "Route", icon: "point.topleft.down.to.point.bottomright.curvepath", selected: session.tool == .route) { setTool(.route) }
                PSIconButton(icon: "circle.dotted", title: "Place via (V while routing)", enabled: session.draft != nil && session.pointer != nil) {
                    if let p = session.pointer { session.addSegment(to: p, via: true, store: model.ecad) }
                }
                PSLabelButton(title: "Via", icon: "circle.circle", selected: session.tool == .via) { setTool(.via) }
                PSLabelButton(title: "Pour", icon: "square.stack.3d.forward.dottedline", selected: session.tool == .pour) { setTool(.pour) }
                PSLabelButton(title: "Outline", icon: "pentagon", selected: session.tool == .outline) { setTool(.outline) }
                PSLabelButton(title: "Keepout", icon: "nosign", selected: session.tool == .keepout) { setTool(.keepout) }
                PSLabelButton(title: "Dimension", icon: "ruler", selected: session.tool == .dimension) { setTool(.dimension) }
                PSVDivider()
                PSSectionTitle(title: "Connect").fixedSize()
                PSLabelButton(title: session.autorouting ? "Routing…" : "Autoroute", icon: "wand.and.stars",
                              enabled: !session.autorouting && airwireCount > 0) { session.autoroute(store: model.ecad) }
                PSLabelButton(title: "Unroute", icon: "eraser",
                              enabled: !session.autorouting && routedCopperCount > 0) { session.unroute(store: model.ecad) }
                PSLabelButton(title: "Settings", icon: "slider.horizontal.3", selected: session.hud) { session.hud.toggle() }
                    .popover(isPresented: $session.hud, arrowEdge: .bottom) {
                        PCBRoutingSettings(model: model).frame(width: 330)
                    }
                PSToolMenu(icon: "arrow.triangle.branch", title: session.mode.rawValue) {
                    ForEach(ECADRoutingMode.allCases, id: \.self) { mode in
                        Button(mode.rawValue) { session.mode = mode }
                    }
                }
                PSToolMenu(icon: "square.3.layers.3d", title: PCBLayerNaming.name(session.layer), enabled: session.draft == nil) {
                    ForEach(board.copperLayers, id: \.self) { layer in
                        Button(PCBLayerNaming.name(layer)) { session.layer = layer }
                    }
                }
                PSVDivider()
                PSSectionTitle(title: "Board").fixedSize()
                PSLabelButton(title: "Rules", icon: "ruler") { session.showingRulesEditor = true }
                PSIconButton(icon: "arrow.uturn.backward", title: "Undo", enabled: model.ecad.canUndo) { model.ecadUndo() }
                PSIconButton(icon: "arrow.uturn.forward", title: "Redo", enabled: model.ecad.canRedo) { model.ecadRedo() }
                PSVDivider()
                PSSectionTitle(title: "Grid").fixedSize()
                PSToolMenu(icon: "square.grid.3x3", title: gridTitle(session.gridStep)) {
                    Button("0.10 mm") { session.gridStep = 0.1 }
                    Button("0.25 mm") { session.gridStep = 0.25 }
                    Button("0.5 mm") { session.gridStep = 0.5 }
                    Button("1.0 mm") { session.gridStep = 1.0 }
                }
                PSIconButton(icon: "circle.grid.cross", title: "Snap to grid", selected: session.snapEnabled) { session.snapEnabled.toggle() }
                PSIconButton(icon: "grid", title: "Show grid", selected: session.gridVisible) { session.gridVisible.toggle() }
                PSIconButton(icon: "square.stack", title: "Single layer view (⇧⌘S)", selected: session.singleLayer) { session.singleLayer.toggle() }
                PSIconButton(icon: "point.3.connected.trianglepath.dotted", title: "Show rat's nest", selected: session.showRats) { session.showRats.toggle() }
                PSVDivider()
                PSSectionTitle(title: "View").fixedSize()
                PSIconButton(icon: "minus.magnifyingglass", title: "Zoom out") { session.zoomRequest -= 1 }
                PSIconButton(icon: "plus.magnifyingglass", title: "Zoom in") { session.zoomRequest += 1 }
                PSIconButton(icon: "arrow.up.left.and.arrow.down.right", title: "Fit board (⌘0)") { session.fitRequest += 1 }
                PSIconButton(icon: "scope", title: "Zoom to selection", enabled: !session.effectiveSelection.isEmpty) { session.zoomToSelectionRequest += 1 }
                PSIconButton(icon: "cube", title: "Open 3D Board") { model.openWorkspace(.board3D) }
                PSIconButton(icon: "macwindow.on.rectangle", title: "Detach PCB layout to its own window") { model.detach(.pcb) }
        }
    }

    private func setTool(_ new: ECADPCBTool) {
        let session = model.pcb
        session.cancelRoute()
        session.tool = new
        if new == .pour { session.status = "Choose a net and draw a polygon. Double-click to finish." }
        if new == .outline { session.status = "Draw a new board outline. Double-click to finish." }
        if new == .route { session.status = "Click a pad to start routing." }
        if new == .via { session.status = "Click a copper trace to place a via." }
        if new == .keepout { session.status = "Draw a keepout polygon on the active layer. Double-click to finish." }
        if new == .dimension { session.status = "Click the start point of the dimension." }
    }

    private func gridTitle(_ step: Double) -> String {
        String(format: "%.2f mm", step)
    }
}

/// Routing settings popover, bound to the shared PCB session.
struct PCBRoutingSettings: View {
    @ObservedObject var model: Workspace

    var body: some View {
        @Bindable var session = model.pcb
        VStack(alignment: .leading, spacing: 10) {
            Text("Routing settings").font(.system(size: 13, weight: .semibold))
            HStack(spacing: 6) {
                PSFieldLabel(title: "Mode")
                Picker("Mode", selection: $session.mode) {
                    ForEach(ECADRoutingMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            HStack(spacing: 6) {
                PSFieldLabel(title: "Corner")
                Picker("Corner", selection: $session.corner) {
                    ForEach(ECADCorner.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden()
            }
            HStack(spacing: 6) {
                PSFieldLabel(title: "Width")
                TextField("mm", value: $session.width, format: .number).psField().frame(width: 64)
                Text("mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
                Menu("Presets") {
                    ForEach([0.25, 0.4, 0.6, 0.8, 1.0, 1.5], id: \.self) { w in
                        Button("\(w) mm") { session.width = w }
                    }
                }.fixedSize().controlSize(.small)
            }
            HStack(spacing: 6) {
                PSFieldLabel(title: "Via Ø")
                TextField("mm", value: $session.viaDiameter, format: .number).psField().frame(width: 54)
                Text("Drill").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("mm", value: $session.viaDrill, format: .number).psField().frame(width: 54)
            }
            HStack(spacing: 6) {
                PSFieldLabel(title: "To layer")
                Picker("Next layer", selection: $session.nextLayer) {
                    ForEach(model.ecad.document.board.copperLayers.filter { $0 != session.layer }, id: \.self) { layer in
                        Text(PCBLayerNaming.name(layer)).tag(layer)
                    }
                }.labelsHidden()
            }
            if let draft = session.draft, let name = ECADRouter.net(for: draft.anchor, in: model.ecad.snapshot) {
                let r = model.ecad.snapshot.netRules[name] ?? ECADRules.rule(for: name, board: model.ecad.document.board)
                Text("Net \(name) · class \(r.className)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text("Clearance \(mm(r.clearance)) mm · track \(mm(r.traceWidth)) mm · via \(mm(r.viaDiameter))/\(mm(r.viaDrill)) mm")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Width and via defaults follow the net class of the pad you start from; values above are edited before routing.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("Space cycles corners · V places a via").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { session.hud = false }.controlSize(.small).keyboardShortcut(.cancelAction)
            }
        }
        .padding(14)
    }

    private func mm(_ value: Double) -> String { String(format: "%.2f", value) }
}

// MARK: - Status bar

struct PCBStatusBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let session = model.pcb
        HStack(spacing: 10) {
            if session.autorouting { ProgressView().controlSize(.mini) }
            Text(session.status).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            if session.effectiveSelection.count > 1 {
                Text("\(session.effectiveSelection.count) selected").foregroundStyle(.secondary)
            }
            Text(String(format: "Grid %.2f mm", session.gridStep)).foregroundStyle(.secondary)
            Text("\(model.ecad.snapshot.airwires.count) unrouted · \(model.ecad.document.traces.count + model.ecad.document.vias.count) copper")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 10).frame(height: 23)
        .background(Color(nsColor: PSColor.toolbar))
    }
}

// MARK: - Canvas host + sheets

struct PCBLayoutCanvasPane: View {
    @ObservedObject var model: Workspace

    private var unplacedComponents: [ECADComponent] {
        let unplaced = model.ecad.snapshot.unplacedComponents
        return model.ecad.components.filter { unplaced.contains($0.id) }
            .sorted { $0.designator.localizedStandardCompare($1.designator) == .orderedAscending }
    }

    var body: some View {
        ECADPCBView(store: model.ecad, session: model.pcb)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                if model.ecad.document.placements.isEmpty, model.pcb.tool != .place {
                    PCBPrompt(model: model, unplaced: unplacedComponents)
                }
            }
            .onAppear {
                model.pcb.changed(model.ecad)
                applyProbe(model.ecad.probe)
            }
            .onChange(of: model.ecad.snapshot) { _, _ in model.pcb.changed(model.ecad) }
            .onChange(of: model.ecad.probe) { _, probe in applyProbe(probe) }
            .sheet(isPresented: Binding(get: { model.pcb.editingFootprint != nil },
                                        set: { if !$0 { model.pcb.editingFootprint = nil } })) {
                if let id = model.pcb.editingFootprint,
                   let component = model.ecad.components.first(where: { $0.id == id }) {
                    ECADFootprintEditor(component: component) { footprint, mapping in
                        let pads = Set(footprint.pads.map(\.padNumber))
                        if !footprint.needsReview && mapping.values.contains(where: { $0.isEmpty || !Set($0).isSubset(of: pads) }) {
                            throw ECADValidationError("Every verified pin must map to existing pads.")
                        }
                        try model.ecad.update { d in
                            if let i = d.components.firstIndex(where: { $0.id == id }) {
                                d.components[i].footprint = footprint; d.components[i].pinToPadNumbers = mapping
                            }
                        }
                        model.pcb.status = "Footprint updated"
                    }
                }
            }
            .sheet(isPresented: Binding(get: { model.pcb.showingRulesEditor },
                                        set: { model.pcb.showingRulesEditor = $0 })) {
                ECADDesignRulesEditor(board: model.ecad.document.board,
                                      netNames: model.ecad.nets.values.map(\.name).sorted()) { updated in
                    try model.ecad.update { $0.board = updated }
                    model.pcb.status = "Design rules updated"
                }
            }
    }

    private func applyProbe(_ probe: ECADProbe?) {
        guard let probe, probe.source != .pcb else { return }
        let session = model.pcb
        switch probe.target {
        case let .component(id):
            session.selection = .component(id); session.multiSelection = [.component(id)]
        case let .pin(pin):
            session.selection = .pin(pin); session.multiSelection = [.pin(pin)]
        case .net:
            session.selection = nil; session.multiSelection = []
        }
        if let p = probe.pcbCenter {
            session.focusPoint = p
            session.focusRequest += 1
        }
    }
}

/// Onboarding prompt shown while the board has no placed parts.
private struct PCBPrompt: View {
    @ObservedObject var model: Workspace
    let unplaced: [ECADComponent]

    var body: some View {
        if model.ecad.components.isEmpty {
            PSWorkspacePrompt(icon: AppWorkspace.pcb.icon, title: "Start your PCB layout",
                              message: "Place components in the schematic or import your circuit, then arrange and route them here.") {
                PSLabelButton(title: "Open Schematic", icon: AppWorkspace.schematic.icon) {
                    model.revealEditor(.schematic)
                }
                PSLabelButton(title: "Open Library", icon: AppWorkspace.library.icon) {
                    model.showLibraryDocument()
                }
            }
        } else {
            PSWorkspacePrompt(icon: AppWorkspace.pcb.icon, title: "Place components on the board",
                              message: "\(unplaced.count == 1 ? "1 schematic component is" : "\(unplaced.count) schematic components are") waiting to be placed. Choose one, then click on the board.") {
                PSToolMenu(icon: "plus.square.on.square", title: "Place Component") {
                    ForEach(unplaced) { component in
                        Button("\(component.designator) · \(component.value)") {
                            model.beginPCBPlacement(component.id)
                        }
                    }
                }
                PSLabelButton(title: "Open Schematic", icon: AppWorkspace.schematic.icon) {
                    model.revealEditor(.schematic)
                }
            }
        }
    }
}

// MARK: - Workspace and detached window

struct PCBLayoutWorkspaceView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if model.shell.isDetached(.pcb) {
            DetachedEditorPlaceholder(model: model, kind: .pcb)
        } else {
            PCBLayoutCanvasPane(model: model)
                .background(Color(nsColor: PSColor.boardCanvas))
        }
    }
}

struct DetachedPCBView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: AppWorkspace.pcb.icon)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Text("PCB Layout").font(.system(size: 12.5, weight: .semibold))
                Text("— \(model.name)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                PSLabelButton(title: "Move to Workspace", icon: "pip.exit") { model.attach(.pcb) }
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Color(nsColor: PSColor.toolbar))
            PSHairline()
            PCBContextBar(model: model)
            PSHairline()
            HStack(spacing: 0) {
                PCBLayoutCanvasPane(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PSVHairline()
                PCBInspector(model: model, detached: true).frame(width: 272)
            }
            PSHairline()
            PCBStatusBar(model: model)
        }
        .background(Color(nsColor: PSColor.window))
    }
}

// MARK: - Inspector

struct PCBInspector: View {
    @ObservedObject var model: Workspace
    var detached = false

    private var session: ECADPCBSession { model.pcb }
    private var board: ECADBoard { model.ecad.document.board }
    private var nets: [ECADNet] { model.ecad.nets.values.sorted { $0.name < $1.name } }
    private var airwireCount: Int { model.ecad.snapshot.airwires.count }
    private var errorIssueCount: Int { session.issues.filter { $0.severity == .error }.count }

    var body: some View {
        @Bindable var session = model.pcb
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PSSectionTitle(title: "Inspector", trailing: "PCB Layout")
                Text(issueSummary).font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(session.issues.isEmpty ? Color.secondary : (errorIssueCount > 0 ? PSColor.danger : PSColor.warning))
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    rulesSection
                    PSHairline()
                    pourSection
                    PSHairline()
                    selectionSection
                    if detached {
                        PSHairline()
                        detachedLayersSection
                        PSHairline()
                        detachedNetsSection
                        PSHairline()
                        detachedUnplacedSection
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
    }

    private var issueSummary: String {
        if session.issues.isEmpty { return "DRC clean" }
        let errors = errorIssueCount, warnings = session.issues.count - errors
        if warnings == 0 { return "\(errors) DRC error\(errors == 1 ? "" : "s")" }
        if errors == 0 { return "\(warnings) DRC warning\(warnings == 1 ? "" : "s")" }
        return "\(errors) error\(errors == 1 ? "" : "s") · \(warnings) warning\(warnings == 1 ? "" : "s")"
    }

    private func mm(_ value: Double) -> String { String(format: "%.2f", value) }
    private func rule(_ net: String) -> ECADNetRule {
        model.ecad.snapshot.netRules[net] ?? ECADRules.rule(for: net, board: board)
    }

    // MARK: Rules

    private var rulesSection: some View {
        PSInspectorSection(title: "Board rules") {
            Text("\(board.copperLayers.count)-layer · clearance \(mm(board.clearance)) mm")
                .font(.system(size: 11))
            Text("Track \(mm(board.traceWidth)) mm · via Ø \(mm(board.viaDiameter)) / drill \(mm(board.viaDrill)) mm")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Hole spacing \(mm(board.holeClearance)) mm · min ring \(mm(board.minAnnularRing)) mm · courtyard \(mm(board.courtyardClearance)) mm")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(board.netClasses.isEmpty ? "No net classes" : "\(board.netClasses.count) net class\(board.netClasses.count == 1 ? "" : "es")")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                Spacer()
                Button("Edit Rules…") { session.showingRulesEditor = true }.controlSize(.small)
            }
        }
    }

    // MARK: Pour

    private var pourSection: some View {
        @Bindable var session = model.pcb
        return PSInspectorSection(title: "Copper pour") {
            HStack(spacing: 6) {
                PSFieldLabel(title: "Net")
                Picker("Net", selection: Binding<String>(get: {
                    session.pourAnchor.flatMap { ECADRouter.net(for: $0, in: model.ecad.snapshot) } ?? ""
                }, set: { name in session.choosePourNet(name, store: model.ecad) })) {
                    Text("Choose net").tag("")
                    ForEach(nets, id: \.name) { Text($0.name).tag($0.name) }
                }.labelsHidden().controlSize(.small)
            }
            Toggle("Thermal relief", isOn: $session.thermal).toggleStyle(.checkbox).font(.system(size: 11))
            HStack(spacing: 6) {
                PSFieldLabel(title: "Priority")
                Stepper("\(session.pourPriority)", value: $session.pourPriority, in: 0...100).font(.system(size: 11))
            }
            HStack(spacing: 6) {
                PSFieldLabel(title: "Clearance")
                TextField("mm", value: $session.pourClearance, format: .number).psField().frame(width: 58)
                Text("mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            Button("Pour board outline") {
                guard let anchor = session.pourAnchor else { session.status = "Choose a pour net first."; return }
                do {
                    try model.ecad.update {
                        $0.pours.append(.init(anchor: anchor, layer: session.layer, boundary: $0.board.outline,
                                              clearance: session.pourClearance, thermalRelief: session.thermal,
                                              priority: session.pourPriority))
                    }
                    session.status = "Pour added"
                } catch { session.status = error.localizedDescription }
            }.controlSize(.small)
        }
    }

    // MARK: Selection

    @ViewBuilder private var selectionSection: some View {
        let selection = session.effectiveSelection
        if selection.count > 1 {
            multiSelectionSection
        } else if let primary = session.selection {
            switch primary {
            case let .component(id): componentSelection(id)
            case let .pin(pin): pinSelection(pin)
            case let .trace(id): traceSelection(id)
            case let .via(id): viaSelection(id)
            case let .pour(id): pourSelection(id)
            case let .keepout(id): keepoutSelection(id)
            case let .dimension(id): dimensionSelection(id)
            }
        } else {
            PSInspectorSection(title: "Selection") {
                Text("Select a component, pad, trace, via, pour, keepout, or dimension on the board. Drag a marquee on empty space to select several objects.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var multiSelectionSection: some View {
        let selection = session.effectiveSelection
        let components = session.selectedComponents.count
        return PSInspectorSection(title: "Selection", trailing: "\(selection.count) items") {
            Text("\(components) component\(components == 1 ? "" : "s") · \(selection.count - components) copper/pour item\(selection.count - components == 1 ? "" : "s")")
                .font(.system(size: 11))
            if components > 0 {
                HStack(spacing: 4) {
                    PSLabelButton(title: "Rotate 90°", icon: "rotate.right") { session.rotate(store: model.ecad) }
                    PSLabelButton(title: "Flip", icon: "arrow.left.arrow.right") { session.rotate(flip: true, store: model.ecad) }
                }
                Text("Rotation and flip apply to the \(components) selected component\(components == 1 ? "" : "s").")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 4) {
                PSLabelButton(title: "Zoom to Fit", icon: "scope") { session.zoomToSelectionRequest += 1 }
                PSLabelButton(title: components > 0 ? "Unplace" : "Delete", icon: "trash", tint: PSColor.danger) {
                    session.deleteSelection(store: model.ecad)
                }
            }
        }
    }

    @ViewBuilder private func componentSelection(_ id: UUID) -> some View {
        if let c = model.ecad.components.first(where: { $0.id == id }) {
            PSInspectorSection(title: "Component") {
                HStack(spacing: 5) {
                    Text(c.designator + " · " + c.value).font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    if c.footprint.needsReview { PSBadge(text: "Footprint review", color: .orange) }
                }
                HStack(spacing: 4) {
                    Button("Edit Footprint…") { session.editingFootprint = id }.controlSize(.small)
                    Button("Show in Schematic") { showInSchematic(c.id) }.controlSize(.small)
                }
                if let placement = model.ecad.document.placements[id] {
                    ECADPlacementEditor(placement: placement,
                        apply: { session.move(id, placement: $0, store: model.ecad) },
                        rotate: { session.rotate(store: model.ecad) },
                        flip: { session.rotate(flip: true, store: model.ecad) },
                        unplace: { session.deleteSelection(store: model.ecad) })
                        .id(id)
                } else {
                    Text("Unplaced").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }
        } else {
            PSInspectorSection(title: "Component") { Text("Component not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func pinSelection(_ pin: PinReference) -> some View {
        let component = model.ecad.components.first(where: { $0.id == pin.componentID })
        PSInspectorSection(title: "Pad") {
            Text("Pin \(pin.pinNumber)" + (component.map { " · \($0.designator)" } ?? ""))
                .font(.system(size: 12.5, weight: .semibold))
            if let netName = ECADRouter.net(for: pin, in: model.ecad.snapshot) {
                Text("Net \(netName)").font(.system(size: 11))
                ruleSummary(rule(netName))
            } else {
                Text("Not connected to a net").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Button("Edit Footprint…") { session.editingFootprint = pin.componentID }.controlSize(.small)
                if let netName = ECADRouter.net(for: pin, in: model.ecad.snapshot) {
                    Button("Select Net") { model.selectNet(netName) }.controlSize(.small)
                }
            }
        }
    }

    private func ruleSummary(_ r: ECADNetRule) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(r.netClassID == nil ? "Rule: board defaults" : "Rule: class \(r.className)")
                .font(.system(size: 10)).foregroundStyle(.secondary)
            Text("Clearance \(mm(r.clearance)) · track \(mm(r.traceWidth))"
                 + (r.minTraceWidth.map { " (min \(mm($0)))" } ?? ""))
                .font(.system(size: 10)).foregroundStyle(.secondary)
            Text("Via Ø \(mm(r.viaDiameter)) / drill \(mm(r.viaDrill)) mm")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }.fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func traceSelection(_ id: UUID) -> some View {
        if let trace = model.ecad.document.traces.first(where: { $0.id == id }) {
            let netName = ECADRouter.net(for: trace.anchor, in: model.ecad.snapshot)
            PSInspectorSection(title: "Trace") {
                Text("Trace" + (netName.map { " · \($0)" } ?? "")).font(.system(size: 12.5, weight: .semibold))
                Text("\(PCBLayerNaming.name(trace.layer)) · \(mm(trace.width)) mm · \(String(format: "%.1f", length(trace.points))) mm")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let netName { ruleSummary(rule(netName)) }
                Button("Delete Trace", role: .destructive) { session.deleteSelection(store: model.ecad) }.controlSize(.small)
            }
        } else {
            PSInspectorSection(title: "Trace") { Text("Trace not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func viaSelection(_ id: UUID) -> some View {
        if let via = model.ecad.document.vias.first(where: { $0.id == id }) {
            let netName = ECADRouter.net(for: via.anchor, in: model.ecad.snapshot)
            PSInspectorSection(title: "Via") {
                Text("Via" + (netName.map { " · \($0)" } ?? "")).font(.system(size: 12.5, weight: .semibold))
                Text("Ø \(mm(via.diameter)) mm · drill \(mm(via.drill)) mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
                if let netName { ruleSummary(rule(netName)) }
                Button("Delete Via", role: .destructive) { session.deleteSelection(store: model.ecad) }.controlSize(.small)
            }
        } else {
            PSInspectorSection(title: "Via") { Text("Via not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func pourSelection(_ id: UUID) -> some View {
        if let pour = model.ecad.document.pours.first(where: { $0.id == id }) {
            PSInspectorSection(title: "Pour") {
                if let netName = ECADRouter.net(for: pour.anchor, in: model.ecad.snapshot) {
                    Text("Pour · \(netName)").font(.system(size: 12.5, weight: .semibold))
                    Text(PCBLayerNaming.name(pour.layer)).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    ruleSummary(rule(netName))
                } else {
                    Text("Pour").font(.system(size: 12.5, weight: .semibold))
                }
                Button("Apply to Selected Pour") {
                    guard let anchor = session.pourAnchor else { session.status = "Choose a net first."; return }
                    do {
                        try model.ecad.update { d in
                            if let i = d.pours.firstIndex(where: { $0.id == id }) {
                                d.pours[i].anchor = anchor; d.pours[i].clearance = session.pourClearance
                                d.pours[i].thermalRelief = session.thermal; d.pours[i].priority = session.pourPriority
                            }
                        }
                        session.status = "Pour updated"
                    } catch { session.status = error.localizedDescription }
                }.controlSize(.small)
                Button("Use Board Outline") {
                    do {
                        try model.ecad.update { d in
                            if let i = d.pours.firstIndex(where: { $0.id == id }) { d.pours[i].boundary = d.board.outline }
                        }
                        session.status = "Pour boundary reset to board outline"
                    } catch { session.status = error.localizedDescription }
                }.controlSize(.small)
                Button("Delete Pour", role: .destructive) { session.deleteSelection(store: model.ecad) }.controlSize(.small)
            }
        } else {
            PSInspectorSection(title: "Pour") { Text("Pour not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func keepoutSelection(_ id: UUID) -> some View {
        if let keepout = model.ecad.document.keepouts.first(where: { $0.id == id }) {
            PSInspectorSection(title: "Keepout") {
                Text("Copper keepout").font(.system(size: 12.5, weight: .semibold))
                HStack(spacing: 6) {
                    PSFieldLabel(title: "Layer")
                    Picker("Layer", selection: Binding(get: { keepout.layer }, set: { layer in
                        do {
                            try model.ecad.update { d in
                                if let i = d.keepouts.firstIndex(where: { $0.id == id }) { d.keepouts[i].layer = layer }
                            }
                            session.status = "Keepout moved to \(PCBLayerNaming.name(layer))"
                        } catch { session.status = error.localizedDescription }
                    })) {
                        ForEach(board.copperLayers, id: \.self) { Text(PCBLayerNaming.name($0)).tag($0) }
                    }.labelsHidden().controlSize(.small)
                }
                Text("\(keepout.boundary.count) vertices · no copper allowed")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                Button("Delete Keepout", role: .destructive) { session.deleteSelection(store: model.ecad) }.controlSize(.small)
            }
        } else {
            PSInspectorSection(title: "Keepout") { Text("Keepout not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func dimensionSelection(_ id: UUID) -> some View {
        if let dimension = model.ecad.document.dimensions.first(where: { $0.id == id }) {
            PSInspectorSection(title: "Dimension") {
                Text(String(format: "%.2f mm", dimension.length))
                    .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                Text(String(format: "Start %.2f, %.2f", dimension.start.x, dimension.start.y))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                Text(String(format: "End %.2f, %.2f", dimension.end.x, dimension.end.y))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                Button("Delete Dimension", role: .destructive) { session.deleteSelection(store: model.ecad) }.controlSize(.small)
            }
        } else {
            PSInspectorSection(title: "Dimension") { Text("Dimension not found.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    private func length(_ points: [ECADPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + ECADGeometry.distance($1.0, $1.1) }
    }

    // MARK: Detached-only browser sections

    private var detachedLayersSection: some View {
        PSInspectorSection(title: "Layers") {
            ForEach(board.copperLayers, id: \.self) { layer in
                let active = session.layer == layer
                Button {
                    if session.draft == nil { session.layer = layer }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: active ? "largecircle.fill.circle" : "circle")
                            .font(.system(size: 10)).foregroundStyle(active ? Color.accentColor : Color.secondary)
                        Text(PCBLayerNaming.name(layer)).font(.system(size: 11.5, weight: active ? .medium : .regular))
                        Spacer()
                    }
                    .padding(.vertical, 2).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(session.draft != nil)
            }
            ForEach(PCBLayerNaming.browserLayers(board: board).filter { !$0.isCopper }, id: \.self) { layer in
                Toggle(PCBLayerNaming.name(layer), isOn: Binding(get: { session.visible.contains(layer) }, set: { on in
                    if on { session.visible.insert(layer) } else { session.visible.remove(layer) }
                })).toggleStyle(.checkbox).font(.system(size: 11))
            }
            Toggle("Rat's nest", isOn: Binding(get: { session.showRats }, set: { session.showRats = $0 }))
                .toggleStyle(.checkbox).font(.system(size: 11))
            Toggle("Single layer", isOn: Binding(get: { session.singleLayer }, set: { session.singleLayer = $0 }))
                .toggleStyle(.checkbox).font(.system(size: 11))
        }
    }

    private var detachedNetsSection: some View {
        PSInspectorSection(title: "Nets", trailing: airwireCount > 0 ? "\(airwireCount) unrouted" : "\(nets.count)") {
            if nets.isEmpty {
                Text("No nets yet. Connect pins on the schematic first.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                ForEach(nets, id: \.name) { net in
                    let r = rule(net.name)
                    PSBrowserRow(icon: "circle.fill", title: net.name, badge: r.className,
                                 badgeColor: r.netClassID == nil ? .secondary : .accentColor,
                                 selected: model.ecad.probe?.target == .net(net.name)) {
                        model.selectNet(net.name)
                    }
                }
            }
        }
    }

    private var detachedUnplacedSection: some View {
        PSInspectorSection(title: "Unplaced", trailing: "\(model.ecad.snapshot.unplacedComponents.count)") {
            let unplaced = model.ecad.components.filter { model.ecad.snapshot.unplacedComponents.contains($0.id) }
            if unplaced.isEmpty {
                Text("All footprints placed.").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            ForEach(unplaced) { c in
                PSBrowserRow(icon: "plus.square", title: c.designator, subtitle: c.value) {
                    model.beginPCBPlacement(c.id)
                }
                .contextMenu { Button("Edit Footprint…") { session.editingFootprint = c.id } }
            }
        }
    }

    private func showInSchematic(_ id: UUID) {
        guard let c = model.ecad.components.first(where: { $0.id == id }) else { return }
        model.ecad.select(.component(id), from: .schematic)
        model.schematic.selectOnly(.component(c.id))
        model.revealEditor(.schematic)
    }
}

// MARK: - Issue metadata

extension ECADBoardIssueKind {
    var title: String {
        switch self {
        case .clearance: return "Clearance"
        case .edge: return "Board edge"
        case .width: return "Trace width"
        case .annularRing: return "Annular ring"
        case .holeSpacing: return "Hole spacing"
        case .courtyard: return "Courtyard"
        case .keepout: return "Keepout"
        case .unrouted: return "Unrouted"
        case .footprintReview: return "Footprint review"
        case .model: return "Model"
        case .other: return "Other"
        }
    }
    var symbol: String {
        switch self {
        case .clearance: return "square.dashed"
        case .edge: return "rectangle.dashed"
        case .width: return "ruler"
        case .annularRing: return "circle.circle"
        case .holeSpacing: return "circle.dotted"
        case .courtyard: return "square.on.square"
        case .keepout: return "nosign"
        case .unrouted: return "point.topleft.down.to.point.bottomright.curvepath"
        case .footprintReview: return "doc.text.magnifyingglass"
        case .model: return "exclamationmark.triangle"
        case .other: return "exclamationmark.circle"
        }
    }
}

// MARK: - Placement editor

struct ECADPlacementEditor: View {
    let placement: PCBPlacement
    let apply: (PCBPlacement) -> Void
    let rotate: () -> Void
    let flip: () -> Void
    let unplace: () -> Void
    @State private var x: Double
    @State private var y: Double
    @State private var rotation: Double
    @State private var bottom: Bool

    init(placement: PCBPlacement, apply: @escaping (PCBPlacement) -> Void,
         rotate: @escaping () -> Void, flip: @escaping () -> Void, unplace: @escaping () -> Void) {
        self.placement = placement
        self.apply = apply; self.rotate = rotate; self.flip = flip; self.unplace = unplace
        _x = State(initialValue: placement.position.x)
        _y = State(initialValue: placement.position.y)
        _rotation = State(initialValue: placement.rotation)
        _bottom = State(initialValue: placement.bottom)
    }

    private var edited: PCBPlacement {
        .init(position: .init(x: x, y: y), rotation: rotation, bottom: bottom)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text("X").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("mm", value: $x, format: .number.precision(.fractionLength(0...3))).psField().frame(width: 54)
                Text("Y").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("mm", value: $y, format: .number.precision(.fractionLength(0...3))).psField().frame(width: 54)
                Text("mm").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                Text("Rot").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("°", value: $rotation, format: .number.precision(.fractionLength(0...1))).psField().frame(width: 54)
                Text("°").font(.system(size: 10)).foregroundStyle(.secondary)
                Toggle("Bottom", isOn: $bottom).toggleStyle(.checkbox).font(.system(size: 10.5))
            }
            HStack(spacing: 6) {
                Button("Apply") { apply(edited) }.disabled(edited == placement).controlSize(.small)
                Button("Rotate 90°") { rotate() }.controlSize(.small)
            }
            HStack(spacing: 6) {
                Button("Flip side") { flip() }.controlSize(.small)
                Button("Unplace", role: .destructive) { unplace() }.controlSize(.small)
            }
        }
        .onChange(of: placement) { _, new in
            x = new.position.x; y = new.position.y; rotation = new.rotation; bottom = new.bottom
        }
    }
}
