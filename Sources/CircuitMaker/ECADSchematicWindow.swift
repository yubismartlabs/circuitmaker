import SwiftUI
import AppKit
import ECADCore

func schematicSheetPath(_ id: UUID, in document: ECADDocument) -> String {
    guard let sheet = document.sheets.first(where: { $0.id == id }) else { return "" }
    guard let parent = sheet.parentID, parent != ECADSheet.rootID else { return sheet.name }
    let prefix = schematicSheetPath(parent, in: document)
    return prefix.isEmpty ? sheet.name : prefix + " / " + sheet.name
}

func schematicToolHint(_ tool: SchematicTool) -> String {
    switch tool {
    case .select: return "Drag to move · ⇧-drag marquee · R rotate · Space-drag pan · ⌘-scroll zoom"
    case .wire: return "Click a pin or wire to start. Click corners, then a destination. Double-click empty space to end."
    case .label: return "Click a pin or wire to place a named net."
    case .bus: return "Click the start and end of the bus."
    case .entry: return "Click a signal pin, then its bus."
    case .port: return "Click to place a sheet port."
    case .power: return "Click to place a global power port."
    case .ground: return "Click to place a GND power port."
    case .junction: return "Click to place a junction on the grid."
    case .text: return "Click to place a text note."
    case .sheet: return "Click to create a child sheet. Double-click a sheet to open it."
    case .place: return "Click to place the component. Escape cancels."
    }
}

// MARK: - Context bar

struct SchematicContextBar: View {
    @ObservedObject var model: Workspace
    private var document: ECADDocument { model.ecad.document }
    private var editor: SchematicEditorState { model.schematic }

    var body: some View {
        PSContextBar {
                PSSectionTitle(title: "Sheet").fixedSize()
                PSToolMenu(icon: "doc.on.doc", title: schematicSheetPath(editor.sheet, in: document)) {
                    ForEach(document.sheets) { sheet in
                        Button(schematicSheetPath(sheet.id, in: document)) { model.navigateSchematic(sheet.id) }
                    }
                }
                if let parent = document.sheets.first(where: { $0.id == editor.sheet })?.parentID {
                    PSIconButton(icon: "arrow.up.to.line", title: "Parent sheet") { model.navigateSchematic(parent) }
                }
                PSVDivider()
                PSSectionTitle(title: "Place").fixedSize()
                PSToolMenu(icon: "plus.square", title: "Component") {
                    Button("Import Current Circuit…") { model.importCurrentCircuitIntoECAD() }
                    Divider()
                    ForEach(PartKind.allCases.filter { ![.custom, .breadboard, .power, .ground].contains($0) }) { kind in
                        Button(kind.title) { model.armSchematicPlacement(kind: kind) }
                    }
                    if !model.customComponents.isEmpty {
                        Divider()
                        ForEach(model.customComponents, id: \.reference.hash) { def in
                            Button(def.name) { model.armSchematicPlacement(definition: def) }
                        }
                    }
                }
                PSVDivider()
                PSSectionTitle(title: "Tools").fixedSize()
                PSLabelButton(title: "Select", icon: "cursorarrow", selected: editor.tool == .select) { editor.tool = .select }
                PSLabelButton(title: "Wire", icon: "point.topleft.down.to.point.bottomright.curvepath", selected: editor.tool == .wire) { editor.tool = .wire }
                PSLabelButton(title: "Label", icon: "tag", selected: editor.tool == .label) { editor.tool = .label }
                PSToolMenu(icon: "point.3.connected.trianglepath.dotted", title: "More",
                           selected: [.bus, .entry, .port, .power, .ground, .junction, .text, .sheet].contains(editor.tool)) {
                    Button("Bus") { editor.tool = .bus }
                    Button("Bus Entry") { editor.tool = .entry }
                    Button("Junction") { editor.tool = .junction }
                    Button("Sheet Port") { editor.tool = .port }
                    Button("Power Port") { editor.tool = .power }
                    Button("Ground") { editor.tool = .ground }
                    Button("Text") { editor.tool = .text }
                    Button("Sheet Symbol") { editor.tool = .sheet }
                }
                PSVDivider()
                PSSectionTitle(title: "Grid").fixedSize()
                PSToolMenu(icon: "square.grid.3x3", title: gridTitle) {
                    Button("1.27 mm") { editor.grid = 1.27 }
                    Button("2.54 mm") { editor.grid = 2.54 }
                    Button("5.08 mm") { editor.grid = 5.08 }
                    Button("Free") { editor.grid = 0 }
                }
                PSIconButton(icon: "circle.grid.cross", title: "Snap to grid", selected: editor.snapEnabled) { editor.snapEnabled.toggle() }
                PSIconButton(icon: "grid", title: "Show grid", selected: editor.gridVisible) { editor.gridVisible.toggle() }
                PSVDivider()
                PSSectionTitle(title: "Edit").fixedSize()
                PSIconButton(icon: "arrow.uturn.backward", title: "Undo", enabled: model.ecad.canUndo) { model.ecadUndo() }
                PSIconButton(icon: "arrow.uturn.forward", title: "Redo", enabled: model.ecad.canRedo) { model.ecadRedo() }
                PSLabelButton(title: "Annotate", icon: "number") {
                    do { try ECADActions.annotate(store: model.ecad); editor.status = "Designators annotated" }
                    catch { editor.status = error.localizedDescription }
                }
                PSVDivider()
                PSSectionTitle(title: "View").fixedSize()
                PSIconButton(icon: "minus.magnifyingglass", title: "Zoom out") { editor.requestZoomOut() }
                PSIconButton(icon: "plus.magnifyingglass", title: "Zoom in") { editor.requestZoomIn() }
                PSIconButton(icon: "arrow.up.left.and.arrow.down.right", title: "Fit sheet (⌘0)") { editor.requestFit() }
                PSIconButton(icon: "scope", title: "Zoom to selection", enabled: !editor.multiSelection.isEmpty) { editor.requestZoomToSelection() }
                PSIconButton(icon: "checkmark.shield", title: "Show ERC markers", selected: editor.showIssues) { editor.showIssues.toggle() }
                PSIconButton(icon: "square.stack.3d.up", title: "Open PCB Layout") { model.revealEditor(.pcb) }
                PSIconButton(icon: "macwindow.on.rectangle", title: "Detach schematic to its own window") { model.detach(.schematic) }
        }
    }

    private var gridTitle: String {
        editor.grid <= 0 ? "Free" : String(format: "%.2f mm", editor.grid)
    }
}

// MARK: - Status bar

struct SchematicStatusBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let editor = model.schematic
        HStack(spacing: 10) {
            Text(schematicToolHint(editor.tool))
                .lineLimit(1).truncationMode(.tail)
            if editor.tool != .select, editor.pendingKind != nil || editor.pendingDefinition != nil {
                Text(editor.pendingKind?.title ?? editor.pendingDefinition?.name ?? "")
                    .foregroundStyle(.secondary).lineLimit(1)
            }
            if editor.tool == .select, editor.multiSelection.count > 1 {
                Text("\(editor.multiSelection.count) selected").foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Text(editor.status).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 10).frame(height: 23)
        .background(Color(nsColor: PSColor.toolbar))
    }
}

// MARK: - Canvas host

struct SchematicCanvasPane: View {
    @ObservedObject var model: Workspace
    private var editor: SchematicEditorState { model.schematic }

    var body: some View {
        ZStack {
            ECADSchematicCanvas(store: model.ecad, editor: editor,
                                enterSheet: { model.navigateSchematic($0) },
                                dropPayload: { payload, point in model.handleSchematicDrop(payload, at: point) })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if model.ecad.components.isEmpty && editor.tool == .select {
                PSWorkspacePrompt(icon: AppWorkspace.schematic.icon, title: "Start your schematic",
                                  message: "Place a component from the Library, or import the parts from your circuit to start wiring.") {
                    PSToolMenu(icon: "plus.square.on.square", title: "Place Component") {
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
                    if model.circuit.parts.isEmpty {
                        PSLabelButton(title: "Open Library", icon: AppWorkspace.library.icon) {
                            model.showLibraryDocument()
                        }
                    } else {
                        PSLabelButton(title: "Import Circuit", icon: "arrow.down.doc") {
                            model.importCurrentCircuitIntoECAD()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            if !model.ecad.document.sheets.contains(where: { $0.id == editor.sheet }) {
                editor.sheet = ECADSheet.rootID
            }
            if let probe = model.ecad.probe, probe.source != .schematic {
                if let id = probe.sheetID, id != editor.sheet { editor.sheet = id }
                editor.focusRequest += 1
            }
        }
        .onChange(of: model.ecad.document.sheets) { _, sheets in
            if !sheets.contains(where: { $0.id == model.schematic.sheet }) {
                model.navigateSchematic(ECADSheet.rootID)
            }
        }
        .onChange(of: model.ecad.probe) { _, probe in
            guard let probe, probe.source != .schematic else { return }
            if let id = probe.sheetID, id != model.schematic.sheet {
                model.schematic.sheet = id
                model.schematic.requestFit()
            }
            model.schematic.focusRequest += 1
        }
    }
}

// MARK: - Workspace and detached window

struct SchematicWorkspaceView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if model.shell.isDetached(.schematic) {
            DetachedEditorPlaceholder(model: model, kind: .schematic)
        } else {
            SchematicCanvasPane(model: model)
                .background(Color(nsColor: PSColor.canvas))
        }
    }
}

struct DetachedSchematicView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: AppWorkspace.schematic.icon)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Text("Schematic").font(.system(size: 12.5, weight: .semibold))
                Text("— \(model.name)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Spacer()
                PSLabelButton(title: "Move to Workspace", icon: "pip.exit") { model.attach(.schematic) }
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(Color(nsColor: PSColor.toolbar))
            PSHairline()
            SchematicContextBar(model: model)
            PSHairline()
            HStack(spacing: 0) {
                SchematicCanvasPane(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PSVHairline()
                SchematicInspector(model: model).frame(width: 264)
            }
            PSHairline()
            SchematicStatusBar(model: model)
        }
        .background(Color(nsColor: PSColor.window))
    }
}

// MARK: - Inspector

struct SchematicInspector: View {
    @ObservedObject var model: Workspace
    @State private var designator = ""
    @State private var value = ""
    @State private var noteText = ""
    @State private var partEditor: ECADComponent?

    private var document: ECADDocument { model.ecad.document }
    private var editor: SchematicEditorState { model.schematic }
    private var issues: [ECADIssue] { ECADERC.check(model.ecad.snapshot) }
    private var singleSelection: SchematicSelection? {
        editor.multiSelection.count == 1 ? editor.selection : nil
    }
    private var selectedComponent: ECADComponent? {
        guard case let .component(id)? = singleSelection else { return nil }
        return document.components.first { $0.id == id }
    }
    private var selectedComponents: [ECADComponent] {
        editor.selectedComponents.compactMap { id in document.components.first { $0.id == id } }
            .sorted { $0.designator < $1.designator }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PSSectionTitle(title: "Inspector", trailing: "Schematic")
                Text(schematicSheetPath(editor.sheet, in: document)).font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    selectionContent
                    PSHairline()
                    sheetSection
                    PSHairline()
                    ercSection
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
        .onAppear { syncFields() }
        .onChange(of: editor.selection) { _, _ in syncFields() }
        .sheet(item: $partEditor) { component in
            ECADPartInspector(component: component) { updated in
                try model.ecad.update { d in
                    guard let i = d.components.firstIndex(where: { $0.id == updated.id }) else { return }
                    d.components[i].value = updated.value; d.components[i].mpn = updated.mpn
                    d.components[i].supplyInfo = updated.supplyInfo; d.components[i].model3D = updated.model3D
                    d.components[i].bodyHeightMM = updated.bodyHeightMM
                }
                editor.status = "Updated \(updated.designator)"
            }
        }
        .sheet(isPresented: Binding(get: { editor.editingFootprintID != nil },
                                   set: { if !$0 { editor.editingFootprintID = nil } })) {
            if let id = editor.editingFootprintID, let component = document.components.first(where: { $0.id == id }) {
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
                    editor.status = "Footprint updated"
                }
            }
        }
    }

    // MARK: Selection sections

    @ViewBuilder private var selectionContent: some View {
        if editor.multiSelection.count > 1 {
            multiSelectionSection
        } else if let selection = singleSelection {
            switch selection {
            case let .component(id): componentSection(id)
            case let .pin(pin): pinSection(pin)
            case let .wire(id): wireSection(id)
            case let .junction(id): junctionSection(id)
            case let .port(id): portSection(id)
            case let .sheet(id): childSheetSection(id)
            case let .label(id): labelSection(id)
            case let .bus(id): busSection(id)
            case let .busEntry(id): busEntrySection(id)
            case let .textNote(id): textNoteSection(id)
            }
        } else {
            VStack(alignment: .leading, spacing: 5) {
                Text("No selection").font(.system(size: 12, weight: .medium))
                Text("Select a component, pin, wire, port, or sheet on the canvas to inspect and edit it. Drag a marquee on empty space to select several items.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var multiSelectionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(editor.multiSelection.count) items selected").font(.system(size: 12.5, weight: .semibold))
                Spacer()
                PSLabelButton(title: "Clear", icon: "xmark") { clearSelection() }
            }
            if !selectedComponents.isEmpty {
                Text(selectedComponents.prefix(12).map(\.designator).joined(separator: ", ")
                     + (selectedComponents.count > 12 ? " …" : ""))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 4) {
                PSLabelButton(title: "Rotate", icon: "rotate.right", enabled: !editor.selectedComponents.isEmpty) { rotateSelection() }
                PSLabelButton(title: "Duplicate", icon: "plus.square.on.square") { duplicateSelection() }
            }
            HStack(spacing: 4) {
                PSLabelButton(title: "Delete", icon: "trash", tint: PSColor.danger) { deleteSelection() }
                PSLabelButton(title: "Zoom to Fit", icon: "scope") { editor.requestZoomToSelection() }
            }
        }
    }

    @ViewBuilder private func componentSection(_ id: UUID) -> some View {
        if let c = document.components.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(c.designator).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if c.footprint.needsReview { PSBadge(text: "Footprint review", color: .orange) }
                }
                Text(c.value).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    PSFieldLabel(title: "Designator")
                    TextField("", text: $designator).psField().onSubmit { updateComponent(c.id) }
                }
                HStack(spacing: 6) {
                    PSFieldLabel(title: "Value")
                    TextField("", text: $value).psField().onSubmit { updateComponent(c.id) }
                }
                HStack(spacing: 5) {
                    Button("Apply") { updateComponent(c.id) }.controlSize(.small)
                    Button("Part properties…") { partEditor = c }.controlSize(.small)
                }
            }
            HStack(spacing: 4) {
                PSLabelButton(title: "Rotate", icon: "rotate.right") { perform { try ECADActions.rotate(c.id, store: model.ecad) } }
                PSLabelButton(title: "Duplicate", icon: "plus.square.on.square") { duplicateSelection() }
                PSLabelButton(title: "PCB", icon: "square.stack.3d.up") { showInPCB(c.id) }
            }
            PSInspectorSection(title: "Pins", trailing: "\(c.symbol.pins.count)") {
                ForEach(c.symbol.pins, id: \.pinNumber) { pin in
                    let ref = PinReference(c.id, pin.pinNumber)
                    PSBrowserRow(icon: "circle", title: pin.pinNumber + " · " + pin.pinName,
                                 subtitle: pin.electricalType.rawValue,
                                 selected: editor.selection == .pin(ref)) {
                        select(.pin(ref), from: .schematic)
                    }
                }
            }
            Button("Edit Footprint…") { editor.editingFootprintID = c.id }.controlSize(.small)
        } else {
            Text("Component not found.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func pinSection(_ pin: PinReference) -> some View {
        let component = document.components.first(where: { $0.id == pin.componentID })
        let symbol = component?.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber })
        Text("Pin \(pin.pinNumber)" + (component.map { " · \($0.designator)" } ?? ""))
            .font(.system(size: 13, weight: .semibold))
        if let symbol {
            Text(symbol.pinName).font(.system(size: 11)).foregroundStyle(.secondary)
            Text("Electrical type: \(symbol.electricalType.rawValue)")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        if let net = model.ecad.snapshot.nets.values.first(where: { $0.pins.contains(pin) }) {
            HStack(spacing: 5) {
                Text("Net").font(.system(size: 10.5)).foregroundStyle(.secondary)
                Text(net.name).font(.system(size: 11, weight: .medium))
            }
            Text("\(net.pins.count) pin\(net.pins.count == 1 ? "" : "s") on this net")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        } else {
            Text("Not connected to a net.").font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
        if let component {
            HStack(spacing: 4) {
                PSLabelButton(title: "Component", icon: "cursorarrow") { select(.component(component.id), from: .schematic) }
                PSLabelButton(title: "Edit Footprint…", icon: "square.dashed") { editor.editingFootprintID = component.id }
            }
        }
    }

    @ViewBuilder private func wireSection(_ id: UUID) -> some View {
        if let wire = document.wires.first(where: { $0.id == id }) {
            Text("Wire").font(.system(size: 13, weight: .semibold))
            Text("\(wire.points.count + 2) points · \(wire.points.count + 1) segment\(wire.points.count == 0 ? "" : "s")")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            PSLabelButton(title: "Delete wire", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        } else {
            Text("Wire not found.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func junctionSection(_ id: UUID) -> some View {
        if let junction = document.junctions.first(where: { $0.id == id }) {
            Text("Junction").font(.system(size: 13, weight: .semibold))
            Text(String(format: "%.2f, %.2f", junction.position.x, junction.position.y))
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
            PSLabelButton(title: "Delete junction", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        }
    }

    @ViewBuilder private func portSection(_ id: UUID) -> some View {
        if let port = document.ports.first(where: { $0.id == id }) {
            Text("Port · \(port.name)").font(.system(size: 13, weight: .semibold))
            Text(port.scope == .sheet ? "Sheet port" : "Global power port")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text("Sheet \(schematicSheetPath(port.sheetID, in: document))")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            PSLabelButton(title: "Delete port", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        } else {
            Text("Port not found.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func childSheetSection(_ id: UUID) -> some View {
        if let sheet = document.sheets.first(where: { $0.id == id }) {
            Text("Sheet · \(sheet.name)").font(.system(size: 13, weight: .semibold))
            Text(schematicSheetPath(sheet.id, in: document)).font(.system(size: 10.5)).foregroundStyle(.secondary)
            let children = document.sheets.filter { $0.parentID == sheet.id }
            if !children.isEmpty {
                Text("\(children.count) child sheet\(children.count == 1 ? "" : "s")")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                PSLabelButton(title: "Open Sheet", icon: "arrow.right.doc.on.clipboard") { model.navigateSchematic(sheet.id) }
                if sheet.id != ECADSheet.rootID {
                    PSLabelButton(title: "Delete", icon: "trash", tint: PSColor.danger) { deleteSelection() }
                }
            }
        }
    }

    @ViewBuilder private func labelSection(_ id: UUID) -> some View {
        if let label = document.labels.first(where: { $0.id == id }) {
            Text("Net label · \(label.name)").font(.system(size: 13, weight: .semibold))
            Text("Sheet \(schematicSheetPath(label.sheetID, in: document))")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            PSLabelButton(title: "Delete label", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        }
    }

    @ViewBuilder private func busSection(_ id: UUID) -> some View {
        if let bus = document.buses.first(where: { $0.id == id }) {
            Text("Bus · \(bus.name)").font(.system(size: 13, weight: .semibold))
            if !bus.signals.isEmpty {
                Text(bus.signals.joined(separator: ", "))
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            PSLabelButton(title: "Delete bus", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        }
    }

    @ViewBuilder private func busEntrySection(_ id: UUID) -> some View {
        if document.busEntries.contains(where: { $0.id == id }) {
            Text("Bus entry").font(.system(size: 13, weight: .semibold))
            PSLabelButton(title: "Delete entry", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        }
    }

    @ViewBuilder private func textNoteSection(_ id: UUID) -> some View {
        if let note = document.textNotes.first(where: { $0.id == id }) {
            Text("Text note").font(.system(size: 13, weight: .semibold))
            Text(String(format: "%.2f, %.2f", note.position.x, note.position.y))
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 5) {
                PSFieldLabel(title: "Text")
                TextField("", text: $noteText, axis: .vertical).lineLimit(2...5).psField()
                Button("Apply") { updateNote(note.id) }.controlSize(.small)
            }
            PSLabelButton(title: "Delete note", icon: "trash", tint: PSColor.danger) { deleteSelection() }
        } else {
            Text("Text note not found.").font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    // MARK: Sheet + ERC

    private var sheetSection: some View {
        PSInspectorSection(title: "Sheets", trailing: "\(document.sheets.count)") {
            ForEach(document.sheets) { sheet in
                PSBrowserRow(icon: "doc.text", title: sheet.name,
                             subtitle: sheet.id == editor.sheet ? "Current sheet" : schematicSheetPath(sheet.id, in: document),
                             selected: sheet.id == editor.sheet) {
                    model.navigateSchematic(sheet.id)
                }
            }
            let rootParts = document.components.filter { $0.sheetID == editor.sheet }
            Text("\(rootParts.count) component\(rootParts.count == 1 ? "" : "s") on this sheet")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
        }
    }

    private var ercSection: some View {
        PSInspectorSection(title: "Electrical rules", trailing: issues.isEmpty ? "Clean" : "\(issues.count)") {
            HStack(spacing: 6) {
                PSBadge(text: issues.isEmpty ? "No issues" : "\(issues.count) issue\(issues.count == 1 ? "" : "s")",
                        color: issues.isEmpty ? .secondary : .orange)
                Spacer()
                Toggle("Markers", isOn: Binding(get: { editor.showIssues }, set: { editor.showIssues = $0 }))
                    .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if issues.isEmpty {
                Text("No electrical rule violations found.").font(.system(size: 10.5)).foregroundStyle(.secondary)
            } else {
                ForEach(issues.prefix(20)) { issue in
                    Button {
                        navigate(issue)
                    } label: {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 10.5)).foregroundStyle(.orange).frame(width: 14)
                            Text(issue.message).font(.system(size: 11))
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3).padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                if issues.count > 20 {
                    Text("+ \(issues.count - 20) more in the ERC panel").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Actions

    private func syncFields() {
        if let c = selectedComponent {
            designator = c.designator
            value = c.value
        } else if case let .textNote(id)? = singleSelection {
            noteText = document.textNotes.first(where: { $0.id == id })?.text ?? ""
        }
    }

    private func updateNote(_ id: UUID) {
        let text = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 2000 else {
            editor.status = "Text notes need 1–2000 characters."; return
        }
        perform {
            try model.ecad.update { d in
                if let i = d.textNotes.firstIndex(where: { $0.id == id }) { d.textNotes[i].text = text }
            }
            editor.status = "Text updated"
        }
    }

    private func clearSelection() {
        editor.clearSelection()
        model.ecad.select(nil, from: .schematic)
    }

    private func select(_ item: SchematicSelection, from view: ECADView) {
        editor.selectOnly(item)
        switch item {
        case let .component(id): model.ecad.select(.component(id), from: view)
        case let .pin(pin): model.ecad.select(.pin(pin), from: view)
        default: break
        }
    }

    private func updateComponent(_ id: UUID) {
        let ref = designator.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ref.isEmpty, !document.components.contains(where: { $0.id != id && $0.designator.uppercased() == ref.uppercased() }) else {
            editor.status = "Use a unique designator."; return
        }
        perform {
            try model.ecad.update { d in
                if let i = d.components.firstIndex(where: { $0.id == id }) {
                    d.components[i].designator = ref; d.components[i].value = value
                }
            }
            editor.status = "Properties updated"
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { editor.status = error.localizedDescription }
    }

    private func rotateSelection() {
        let ids = Set(editor.selectedComponents)
        guard !ids.isEmpty else { editor.status = "Select a component to rotate."; return }
        perform {
            try ECADActions.rotate(ids, store: model.ecad)
            editor.status = "Rotated \(ids.count) component\(ids.count == 1 ? "" : "s")"
        }
    }

    private func duplicateSelection() {
        let ids = editor.selectedComponents.sorted()
        guard !ids.isEmpty else { editor.status = "Select a component to duplicate."; return }
        do {
            let newIDs = try ECADActions.duplicate(ids, store: model.ecad)
            guard !newIDs.isEmpty else { return }
            let items = Set(newIDs.map { SchematicSelection.component($0) })
            editor.setSelection(items, primary: .component(newIDs[0]))
            model.ecad.select(.component(newIDs[0]), from: .schematic)
            editor.status = "Duplicated \(newIDs.count) component\(newIDs.count == 1 ? "" : "s")"
        } catch { editor.status = error.localizedDescription }
    }

    private func deleteSelection() {
        let items = editor.multiSelection
        guard !items.isEmpty else { return }
        do {
            try ECADActions.delete(items, store: model.ecad)
            editor.clearSelection()
            model.ecad.select(nil, from: .schematic)
            editor.status = "Deleted \(items.count) item\(items.count == 1 ? "" : "s")"
        } catch { editor.status = error.localizedDescription }
    }

    private func showInPCB(_ id: UUID) {
        model.ecad.select(.component(id), from: .pcb)
        if let index = document.components.firstIndex(where: { $0.id == id }) {
            let component = document.components[index]
            editor.selectOnly(.component(component.id))
        }
        model.pcb.setSelection([.component(id)], primary: .component(id), store: model.ecad)
        model.revealEditor(.pcb)
    }

    private func navigate(_ issue: ECADIssue) {
        if let id = issue.sheetID, id != editor.sheet {
            model.schematic.sheet = id
            model.schematic.requestFit()
        }
        if let pin = issue.pin {
            editor.selectOnly(.pin(pin))
            model.ecad.select(.pin(pin), from: .schematic)
            editor.focusRequest += 1
        } else if issue.sheetID != nil {
            model.ecad.select(nil, from: .schematic)
            editor.requestFit()
        }
        editor.status = issue.message
    }
}
