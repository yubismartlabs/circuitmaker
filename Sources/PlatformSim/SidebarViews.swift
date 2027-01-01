import SwiftUI
import AppKit
import ECADCore

// MARK: - Design browser

/// Hierarchical design tree replacing the old tabbed sidebar. Every section and row
/// reflects real project, ECAD, library, simulation, and firmware data.
struct DesignBrowserView: View {
    @ObservedObject var model: Workspace
    @State private var partEditor: ECADComponent?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet.indent")
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                Text("Design Browser").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(Color(nsColor: PSColor.toolbar))
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(DesignBrowserSection.allCases) { section in
                        DesignBrowserSectionView(model: model, section: section) { component in
                            partEditor = component
                        }
                    }
                }
                .padding(.vertical, 5)
                .padding(.horizontal, 5)
            }
        }
        .background(Color(nsColor: PSColor.panel))
        .sheet(item: $partEditor) { component in
            ECADPartInspector(component: component) { updated in
                try model.ecad.update { d in
                    guard let i = d.components.firstIndex(where: { $0.id == updated.id }) else { return }
                    d.components[i].value = updated.value
                    d.components[i].mpn = updated.mpn
                    d.components[i].supplyInfo = updated.supplyInfo
                    d.components[i].model3D = updated.model3D
                    d.components[i].bodyHeightMM = updated.bodyHeightMM
                }
                model.schematic.status = "Updated \(updated.designator)"
            }
        }
    }
}

// MARK: - Disclosure header

private struct BrowserDisclosureRow: View {
    let section: DesignBrowserSection
    let expanded: Bool
    var trailing: String? = nil
    var badge: String? = nil
    var badgeColor: Color = .secondary
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .frame(width: 10)
                Image(systemName: section.icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 15)
                Text(section.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let badge { PSBadge(text: badge, color: badgeColor) }
                if let trailing, !trailing.isEmpty {
                    Text(trailing).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(.horizontal, 5).frame(height: 25)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovered ? Color(nsColor: PSColor.hover) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(expanded ? "Collapse" : "Expand") \(section.title)")
        .onHover { hovered = $0 }
    }
}

// MARK: - Browser row

private struct BrowserRow: View {
    var icon: String? = nil
    var iconColor: Color? = nil
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var badgeColor: Color = .secondary
    var selected = false
    var indentation: CGFloat = 0
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(iconColor ?? (selected ? Color.accentColor : Color.secondary))
                        .frame(width: 15)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                        .lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 9.5)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                Spacer(minLength: 2)
                if let badge { PSBadge(text: badge, color: badgeColor) }
            }
            .padding(.leading, 5 + indentation)
            .padding(.trailing, 5)
            .padding(.vertical, subtitle == nil ? 4 : 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(nsColor: PSColor.rowSelection)
                        : (hovered ? Color(nsColor: PSColor.hover) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: - Section contents

private struct DesignBrowserSectionView: View {
    @ObservedObject var model: Workspace
    let section: DesignBrowserSection
    let onEditProperties: (ECADComponent) -> Void

    private var shell: WorkspaceShellModel { model.shell }
    private var document: ECADDocument { model.ecad.document }
    private var expanded: Bool { shell.isBrowserSectionExpanded(section) }
    private var builtInKinds: [PartKind] { PartKind.allCases.filter { $0 != .custom } }
    private var sortedComponents: [ECADComponent] {
        document.components.sorted { $0.designator.localizedStandardCompare($1.designator) == .orderedAscending }
    }
    private var unplacedCount: Int { model.ecad.snapshot.unplacedComponents.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            BrowserDisclosureRow(section: section, expanded: expanded,
                                 trailing: trailingText, badge: badgeText, badgeColor: .orange) {
                shell.toggleBrowserSection(section)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 1) {
                    sectionContent
                }
                .padding(.leading, 12)
                .padding(.bottom, 3)
            }
        }
    }

    private var trailingText: String {
        switch section {
        case .project: return ""
        case .electronics: return "\(model.circuit.parts.count) parts"
        case .schematics: return "\(document.sheets.count)"
        case .pcb: return "\(document.placements.count) placed"
        case .components: return "\(document.components.count)"
        case .libraries: return "\(builtInKinds.count + model.customComponents.count)"
        case .manufacturing: return ""
        case .simulation: return model.state
        case .firmware: return "\(model.files.count)"
        }
    }

    private var badgeText: String? {
        switch section {
        case .pcb:
            let pending = model.syncPlan.componentChangeCount + model.syncPlan.netChangeCount
            if unplacedCount > 0 { return "\(unplacedCount) unplaced" }
            if pending > 0 { return "\(pending) sync" }
            return nil
        case .schematics:
            let issues = ECADERC.check(model.ecad.snapshot).count
            return issues > 0 ? "\(issues)" : nil
        default:
            return nil
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch section {
        case .project: projectContent
        case .electronics: electronicsContent
        case .schematics: schematicsContent
        case .pcb: pcbContent
        case .components: componentsContent
        case .libraries: librariesContent
        case .manufacturing: manufacturingContent
        case .simulation: simulationContent
        case .firmware: firmwareContent
        }
    }

    // MARK: Project

    @ViewBuilder
    private var projectContent: some View {
        BrowserRow(icon: "folder", title: model.name,
                   subtitle: model.folder?.path ?? "Not saved to a folder",
                   badge: model.hasUnsavedChanges ? "Edited" : nil, badgeColor: .orange,
                   selected: shell.workspace == .design && !model.pcbMode) {
            shell.selectWorkspace(.design)
        }
        .contextMenu {
            Button("Open Project Workspace") { shell.selectWorkspace(.design) }
            Button("Save Project") { model.save() }
            Button("Reveal in Finder") { model.revealInFinder() }
                .disabled(model.folder == nil)
            Divider()
            Button("New Source File…") { model.newFile() }
            Button("Open Sketch Folder…") { model.open() }
        }
        HStack(spacing: 5) {
            Image(systemName: model.installing ? "arrow.down.circle"
                            : (Toolchain.installed ? "checkmark.circle" : "exclamationmark.circle"))
                .font(.system(size: 10))
                .foregroundStyle(Toolchain.installed ? PSColor.success : Color.orange)
            Text(model.toolStatus).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 5).padding(.top, 2)
        if model.installing {
            if let fraction = model.installUpdate?.fraction {
                ProgressView(value: fraction).controlSize(.mini).padding(.horizontal, 5)
            } else {
                ProgressView().controlSize(.mini).padding(.horizontal, 5)
            }
        }
    }

    // MARK: Electronics Design

    @ViewBuilder
    private var electronicsContent: some View {
        BrowserRow(icon: AppWorkspace.design.icon, title: "Electronics Design",
                   subtitle: "\(model.circuit.parts.count) parts · \(model.circuit.wires.count) wires · \(model.files.count) firmware file\(model.files.count == 1 ? "" : "s")",
                   selected: shell.workspace == .design) {
            shell.selectWorkspace(.design)
        }
        .contextMenu {
            Button("Open Electronics Design") { shell.selectWorkspace(.design) }
            Button("Check Schematic") { model.checkSchematic() }
            Button(model.pcbMode ? "Return to Circuit" : "Open Legacy PCB Editor") {
                model.pcbMode.toggle()
                shell.selectWorkspace(.design)
            }
            Divider()
            Button("Open Component Builder…") { model.editComponent() }
        }
        BrowserRow(icon: AppWorkspace.schematic.icon, title: "Schematic",
                   subtitle: "\(document.sheets.count) sheet\(document.sheets.count == 1 ? "" : "s") · \(document.components.count) components",
                   selected: shell.workspace == .schematic) {
            model.revealEditor(.schematic)
        }
        BrowserRow(icon: AppWorkspace.pcb.icon, title: "PCB Layout",
                   subtitle: "\(document.placements.count) placed · \(document.traces.count) traces",
                   badge: unplacedCount > 0 ? "\(unplacedCount) unplaced" : nil, badgeColor: .orange,
                   selected: shell.workspace == .pcb) {
            model.revealEditor(.pcb)
        }
        BrowserRow(icon: AppWorkspace.board3D.icon, title: "3D PCB",
                   subtitle: "\(document.placements.count) parts · \(model.board3D.collisions.count) collision\(model.board3D.collisions.count == 1 ? "" : "s")",
                   selected: shell.workspace == .board3D) {
            shell.selectWorkspace(.board3D)
        }
        BrowserRow(icon: AppWorkspace.simulation.icon, title: "Simulation",
                   subtitle: "\(model.state) · \(model.files.count) file\(model.files.count == 1 ? "" : "s")",
                   selected: shell.workspace == .simulation) {
            shell.selectWorkspace(.simulation)
        }
    }

    // MARK: Schematics

    @ViewBuilder
    private var schematicsContent: some View {
        let editor = model.schematic
        let sheets = flattenedSheets()
        ForEach(sheets, id: \.sheet.id) { item in
            let sheet = item.sheet
            let isCurrent = editor.sheet == sheet.id
            let count = document.components.filter { $0.sheetID == sheet.id }.count
            BrowserRow(icon: sheet.id == ECADSheet.rootID ? "doc.text" : "doc.on.doc",
                       title: sheet.name,
                       subtitle: "\(count) component\(count == 1 ? "" : "s")" + (isCurrent && shell.workspace == .schematic ? " · current" : ""),
                       selected: shell.workspace == .schematic && isCurrent,
                       indentation: CGFloat(item.depth) * 11) {
                model.navigateSchematic(sheet.id)
                model.revealEditor(.schematic)
            }
            .contextMenu {
                Button("Open") {
                    model.navigateSchematic(sheet.id)
                    model.revealEditor(.schematic)
                }
                Divider()
                Button("Rename Sheet…") { model.renameSheet(sheet.id) }
                Button("Delete Sheet") { model.deleteSheet(sheet.id) }
                    .disabled(sheet.id == ECADSheet.rootID)
            }
        }
        let onSheet = document.components.filter { $0.sheetID == editor.sheet }
            .sorted { $0.designator.localizedStandardCompare($1.designator) == .orderedAscending }
        if onSheet.isEmpty {
            Text(document.components.isEmpty ? "No components yet." : "No components on this sheet.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
                .padding(.leading, 5).padding(.top, 2)
        } else {
            subheader("On sheet", trailing: "\(onSheet.count)")
            ForEach(onSheet) { component in
                BrowserRow(icon: "cpu", title: component.designator,
                           subtitle: "\(component.value) · \(component.footprint.pads.count) pads",
                           badge: component.footprint.needsReview ? "Review" : nil, badgeColor: .orange,
                           selected: isComponentSelected(component.id)) {
                    selectInSchematic(component)
                }
                .contextMenu {
                    Button("Show in PCB") { model.showComponentInPCB(component.id) }
                    Button("Edit Footprint…") { model.editFootprint(component.id) }
                    Divider()
                    Button("Edit Properties…") { onEditProperties(component) }
                }
            }
        }
    }

    private func flattenedSheets() -> [(sheet: ECADSheet, depth: Int)] {
        var result: [(ECADSheet, Int)] = []
        var visited = Set<UUID>()
        func visit(_ parent: UUID?, depth: Int) {
            let children = document.sheets.filter { $0.parentID == parent }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for child in children where !visited.contains(child.id) {
                visited.insert(child.id)
                result.append((child, depth))
                visit(child.id, depth: depth + 1)
            }
        }
        visit(nil, depth: 0)
        for sheet in document.sheets where !visited.contains(sheet.id) {
            visited.insert(sheet.id)
            result.append((sheet, 0))
        }
        return result
    }

    // MARK: PCB Layouts

    @ViewBuilder
    private var pcbContent: some View {
        let board = document.board
        let airwires = model.ecad.snapshot.airwires.count
        let unplaced = model.ecad.snapshot.unplacedComponents
        BrowserRow(icon: AppWorkspace.pcb.icon, title: "Board",
                   subtitle: "\(board.copperLayers.count) copper layers · \(document.traces.count) traces · \(document.vias.count) vias",
                   badge: airwires > 0 ? "\(airwires) unrouted" : nil, badgeColor: .orange,
                   selected: shell.workspace == .pcb) {
            model.revealEditor(.pcb)
        }
        .contextMenu {
            Button("Open PCB Layout") { model.revealEditor(.pcb) }
            Button("Run Design Rule Check") { model.showDRC() }
            Button("Design Rules…") { model.pcb.showingRulesEditor = true }
            Divider()
            Button("Update from Schematic") { model.applySyncToPCB() }
                .disabled(!model.syncPlan.hasLogicalChanges)
        }
        subheader("Layers", trailing: "\(model.pcb.visible.count) shown")
        ForEach(PCBLayerNaming.browserLayers(board: board), id: \.self) { layer in
            layerRow(layer)
        }
        subheader("Components", trailing: "\(document.components.count)")
        if sortedComponents.isEmpty {
            Text("No components.").font(.system(size: 10)).foregroundStyle(.tertiary)
                .padding(.leading, 5).padding(.vertical, 1)
        }
        ForEach(sortedComponents) { component in
            let placed = !unplaced.contains(component.id)
            BrowserRow(icon: "cpu", title: component.designator,
                       subtitle: component.value,
                       badge: placed ? (component.footprint.needsReview ? "Review" : nil) : "Unplaced",
                       badgeColor: .orange,
                       selected: model.pcb.multiSelection.contains(.component(component.id))) {
                if placed {
                    model.showComponentInPCB(component.id)
                } else {
                    model.revealEditor(.pcb)
                    model.beginPCBPlacement(component.id)
                }
            }
            .contextMenu {
                Button("Place on Board") {
                    model.revealEditor(.pcb)
                    model.beginPCBPlacement(component.id)
                }
                Button("Zoom to Component") {
                    model.showComponentInPCB(component.id)
                }
                .disabled(!placed)
                Button("Show in Schematic") { model.showComponentInSchematic(component.id) }
                Divider()
                Button("Edit Footprint…") {
                    model.revealEditor(.pcb)
                    model.pcb.editingFootprint = component.id
                }
            }
        }
        subheader("Nets", trailing: airwires > 0 ? "\(airwires) unrouted" : "\(model.ecad.nets.count)")
        let nets = model.ecad.nets.values.sorted { $0.name < $1.name }
        if nets.isEmpty {
            Text("No nets yet.").font(.system(size: 10)).foregroundStyle(.tertiary)
                .padding(.leading, 5).padding(.vertical, 1)
        }
        ForEach(nets, id: \.name) { net in
            let rule = netRule(net.name, board: board)
            BrowserRow(icon: "circle.fill", title: net.name,
                       subtitle: "\(net.pins.count) pin\(net.pins.count == 1 ? "" : "s")",
                       badge: rule.className,
                       badgeColor: rule.netClassID == nil ? .secondary : PSColor.accent,
                       selected: model.ecad.probe?.target == .net(net.name)) {
                if shell.workspace != .pcb { model.revealEditor(.pcb) }
                model.selectNet(net.name)
            }
        }
    }

    @ViewBuilder
    private func layerRow(_ layer: PCBLayer) -> some View {
        let session = model.pcb
        let visible = session.visible.contains(layer)
        HStack(spacing: 4) {
            if layer.isCopper {
                Button {
                    if session.draft == nil { session.layer = layer }
                } label: {
                    Image(systemName: session.layer == layer ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 10.5))
                        .foregroundStyle(session.layer == layer ? layerColor(layer) : Color.secondary)
                        .frame(width: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(session.draft != nil)
                .help("Make \(PCBLayerNaming.name(layer)) the active layer")
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(layerColor(layer))
                    .frame(width: 8, height: 8)
                    .frame(width: 14)
            }
            Button {
                if visible { session.visible.remove(layer) } else { session.visible.insert(layer) }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: visible ? "checkmark.square.fill" : "square")
                        .font(.system(size: 10.5))
                        .foregroundStyle(visible ? Color.secondary : Color.secondary.opacity(0.5))
                    Text(PCBLayerNaming.name(layer))
                        .font(.system(size: 11, weight: layer.isCopper && session.layer == layer ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(visible ? "Hide \(PCBLayerNaming.name(layer))" : "Show \(PCBLayerNaming.name(layer))")
        }
        .padding(.leading, 5 + 4).padding(.trailing, 5).padding(.vertical, 2.5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func netRule(_ name: String, board: ECADBoard) -> ECADNetRule {
        model.ecad.snapshot.netRules[name] ?? ECADRules.rule(for: name, board: board)
    }

    // MARK: Components

    @ViewBuilder
    private var componentsContent: some View {
        if sortedComponents.isEmpty {
            Text("No ECAD components yet. Place parts in the schematic or import the circuit.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 5).padding(.vertical, 2)
        }
        ForEach(sortedComponents) { component in
            let placed = document.placements[component.id] != nil
            BrowserRow(icon: "cpu", title: component.designator,
                       subtitle: "\(component.value) · \(component.footprint.pads.count) pads",
                       badge: !placed ? "Unplaced" : (component.footprint.needsReview ? "Review" : nil),
                       badgeColor: .orange,
                       selected: isComponentSelected(component.id)) {
                crossProbeComponent(component.id)
            }
            .contextMenu {
                Button("Show in Schematic") { model.showComponentInSchematic(component.id) }
                Button("Show in PCB") { model.showComponentInPCB(component.id) }
                Divider()
                Button("Edit Properties…") { onEditProperties(component) }
                Button("Edit Footprint…") { editComponentFootprint(component) }
            }
        }
    }

    private func isComponentSelected(_ id: UUID) -> Bool {
        if model.ecad.probe?.componentIDs.contains(id) == true { return true }
        switch shell.workspace {
        case .schematic: return model.schematic.multiSelection.contains(.component(id))
        case .pcb: return model.pcb.multiSelection.contains(.component(id))
        default: return false
        }
    }

    private func crossProbeComponent(_ id: UUID) {
        switch shell.workspace {
        case .schematic:
            guard let component = document.components.first(where: { $0.id == id }) else { return }
            model.schematic.sheet = component.sheetID
            model.schematic.selectOnly(.component(id))
            model.ecad.select(.component(id), from: .schematic)
            model.schematic.focusRequest += 1
        case .pcb:
            model.showComponentInPCB(id)
        case .board3D:
            model.ecad.select(.component(id), from: .board3D)
            if document.placements[id] != nil { model.board3D.focusRequest += 1 }
        case .design, .simulation, .library:
            model.showComponentInSchematic(id)
        }
    }

    private func selectInSchematic(_ component: ECADComponent) {
        model.revealEditor(.schematic)
        model.schematic.sheet = component.sheetID
        model.schematic.selectOnly(.component(component.id))
        model.ecad.select(.component(component.id), from: .schematic)
        model.schematic.focusRequest += 1
    }

    private func editComponentFootprint(_ component: ECADComponent) {
        if shell.workspace == .pcb {
            model.revealEditor(.pcb)
            model.pcb.editingFootprint = component.id
        } else {
            model.editFootprint(component.id)
        }
    }

    // MARK: Libraries

    @ViewBuilder
    private var librariesContent: some View {
        HStack(spacing: 1) {
            PSIconButton(icon: "plus.square", title: "New Component…") { model.editComponent() }
            PSIconButton(icon: "tray.and.arrow.down", title: "Import KiCad / SnapEDA…") {
                if let definition = model.importCAD() { model.editComponent(definition) }
            }
            PSIconButton(icon: "shippingbox", title: "Import Component Package…") { model.importComponentPackage() }
            Spacer(minLength: 0)
            PSIconButton(icon: "books.vertical", title: "Open Library document",
                         selected: shell.workspace == .library) {
                model.showLibraryDocument()
            }
        }
        .padding(.leading, 2)
        subheader("Built-in", trailing: "\(builtInKinds.count)")
        ForEach(builtInKinds, id: \.self) { kind in
            libraryRow(kind: kind, definition: nil, title: kind.title, subtitle: "Built-in")
        }
        subheader("Local Library", trailing: "\(model.customComponents.count)")
        if model.customComponents.isEmpty {
            Text("No local components yet.")
                .font(.system(size: 10)).foregroundStyle(.tertiary)
                .padding(.leading, 5).padding(.vertical, 1)
        }
        ForEach(model.customComponents, id: \.reference.hash) { definition in
            libraryRow(kind: nil, definition: definition, title: definition.name,
                       subtitle: "v\(definition.version) · \(definition.pins.count) pins")
        }
    }

    private func libraryRow(kind: PartKind?, definition: ComponentDefinition?,
                            title: String, subtitle: String) -> some View {
        let icon = definition != nil ? "square.stack.3d.up" : circuitIcon(for: kind ?? .led)
        let addsToCircuit = shell.workspace == .design || shell.workspace == .simulation
        return Button {
            if addsToCircuit {
                if let definition { model.addCustom(definition) }
                else if let kind { model.add(kind) }
            } else {
                model.armSchematicPlacement(kind: definition == nil ? kind : nil, definition: definition)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 16)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                if kind == .uno || kind == .breadboard {
                    Image(systemName: "pin").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 3.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(addsToCircuit ? "Add \(title) to the circuit" : "Place \(title) on the schematic")
        .onDrag {
            if let definition { return ComponentDrag.provider(reference: definition.reference) }
            return ComponentDrag.provider(kind ?? .led)
        } preview: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
        }
        .contextMenu {
            Button("Place on Schematic") {
                model.armSchematicPlacement(kind: definition == nil ? kind : nil, definition: definition)
            }
            Button("Add to Circuit") {
                if let definition { model.addCustom(definition) }
                else if let kind { model.add(kind) }
            }
            .disabled(kind == .uno && model.circuit.parts.contains { $0.kind == .uno })
            if let definition {
                Divider()
                Button("Edit in Builder…") { model.editComponent(definition) }
                Button("Export Package…") { model.exportComponent(definition) }
            }
            Divider()
            Button("Open Library Document") { model.showLibraryDocument() }
        }
    }

    // MARK: Manufacturing

    @ViewBuilder
    private var manufacturingContent: some View {
        let needsReview = ECADManufacturingExport.needsFabricationWarning(model.ecad.snapshot)
        BrowserRow(icon: "shippingbox", title: "Fabrication Files",
                   subtitle: "Gerber, drill, BOM, pick-and-place",
                   badge: needsReview ? "Review" : nil, badgeColor: .orange) {
            model.exportManufacturingFiles(fabrication: true)
        }
        .contextMenu {
            Button("Export Fabrication Files…") { model.exportManufacturingFiles(fabrication: true) }
        }
        BrowserRow(icon: "list.bullet.rectangle", title: "BOM", subtitle: "Bill of materials") {
            model.exportManufacturingFiles(fabrication: false)
        }
        .contextMenu {
            Button("Export BOM…") { model.exportManufacturingFiles(fabrication: false) }
        }
        BrowserRow(icon: "cube", title: "3D Model (USDZ)", subtitle: "Board and components for USDZ viewers") {
            model.exportBoardModel("usdz")
        }
        .contextMenu {
            Button("Export USDZ…") { model.exportBoardModel("usdz") }
        }
        BrowserRow(icon: "cube.transparent", title: "3D Model (OBJ)", subtitle: "Wavefront OBJ mesh") {
            model.exportBoardModel("obj")
        }
        .contextMenu {
            Button("Export OBJ…") { model.exportBoardModel("obj") }
        }
        if !model.manufacturingStatus.isEmpty {
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "info.circle").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(model.manufacturingStatus).font(.system(size: 10)).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 5).padding(.top, 2)
        }
    }

    // MARK: Simulation

    @ViewBuilder
    private var simulationContent: some View {
        BrowserRow(icon: AppWorkspace.simulation.icon, title: "Simulation",
                   subtitle: "\(model.state) · \(model.files.count) source file\(model.files.count == 1 ? "" : "s")",
                   badge: model.stale ? "Code changed" : nil, badgeColor: .orange,
                   selected: shell.workspace == .simulation) {
            shell.selectWorkspace(.simulation)
        }
        .contextMenu {
            Button("Open Simulation") { shell.selectWorkspace(.simulation) }
            Button("Run") { model.run() }.disabled(model.state == "Compiling")
            Button("Stop") { model.stop() }.disabled(model.state == "Stopped")
        }
        HStack(spacing: 2) {
            PSIconButton(icon: "play.fill", title: "Run simulation", enabled: model.state != "Compiling") {
                model.run()
            }
            PSIconButton(icon: model.state == "Paused" ? "play.fill" : "pause.fill",
                         title: model.state == "Paused" ? "Resume simulation" : "Pause simulation",
                         enabled: model.state == "Running" || model.state == "Paused") {
                if model.state == "Paused" { model.resume() } else { model.pause() }
            }
            PSIconButton(icon: "stop.fill", title: "Stop simulation", enabled: model.state != "Stopped") {
                model.stop()
            }
            PSIconButton(icon: "arrow.counterclockwise", title: "Reset simulation",
                         enabled: model.state != "Compiling") { model.run() }
            Spacer(minLength: 0)
        }
        .padding(.leading, 3).padding(.vertical, 1)
        BrowserRow(icon: "scope", title: "Live Probe",
                   subtitle: model.simulationProbeVisible ? "Overlay visible in Simulation" : "Overlay hidden",
                   badge: model.simulationProbeVisible ? "On" : nil,
                   badgeColor: PSColor.accent,
                   selected: model.simulationProbeVisible) {
            if !model.simulationProbeVisible { shell.selectWorkspace(.simulation) }
            model.simulationProbeVisible.toggle()
        }
        BrowserRow(icon: "chart.xyaxis.line", title: "Waveforms",
                   subtitle: model.waveformHistory.isEmpty ? "Recorded simulation levels"
                                                            : "\(model.waveformHistory.count) frames recorded",
                   selected: bottomShown(.waveforms)) {
            model.showBottomTab(.waveforms)
        }
        BrowserRow(icon: "terminal", title: "Simulation Log",
                   subtitle: model.simulationLog.isEmpty ? "No log entries"
                                                         : "\(model.simulationLog.count) entries",
                   selected: bottomShown(.simulation)) {
            model.showBottomTab(.simulation)
        }
        BrowserRow(icon: "cable.connector", title: "Serial Monitor",
                   subtitle: model.serial.isEmpty ? "No serial output" : "\(model.serial.count) characters",
                   selected: bottomShown(.serial)) {
            model.showBottomTab(.serial)
        }
    }

    private func bottomShown(_ tab: BottomPanelTab) -> Bool {
        let layout = shell.layout(for: shell.workspace)
        return layout.bottomVisible && shell.resolvedBottomTab() == tab
    }

    // MARK: Firmware

    @ViewBuilder
    private var firmwareContent: some View {
        ForEach(model.files.keys.sorted(), id: \.self) { file in
            let selected = shell.workspace == .design && model.selectedFile == file
            BrowserRow(icon: "doc.text", title: file,
                       subtitle: selected ? "Open in editor" : nil,
                       selected: selected) {
                model.openSourceFile(file)
            }
            .contextMenu {
                Button("Open") { model.openSourceFile(file) }
                Divider()
                Button("New Source File…") { model.newFile() }
            }
        }
        Button {
            model.newFile()
        } label: {
            Label("New Source File…", systemImage: "doc.badge.plus")
                .font(.system(size: 10.5, weight: .medium))
        }
        .buttonStyle(.plain)
        .foregroundStyle(PSColor.accent)
        .padding(.leading, 5).padding(.top, 3)
    }

    // MARK: Shared helpers

    private func subheader(_ title: String, trailing: String? = nil, indent: CGFloat = 0) -> some View {
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 8.5, weight: .semibold)).tracking(0.4)
                .foregroundStyle(.tertiary)
            Spacer(minLength: 0)
            if let trailing, !trailing.isEmpty {
                Text(trailing).font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(.leading, 5 + indent).padding(.trailing, 5)
        .padding(.top, 4).padding(.bottom, 1)
    }

    private func layerColor(_ layer: PCBLayer) -> Color {
        switch layer {
        case .topCopper: return .red
        case .bottomCopper: return .blue
        case .innerCopper1: return .green
        case .innerCopper2: return .purple
        case .topSilkscreen, .bottomSilkscreen: return .primary.opacity(0.75)
        case .topSoldermask, .bottomSoldermask: return .green.opacity(0.7)
        case .boardOutline: return .primary
        case .courtyard: return .cyan
        case .fabrication: return .teal
        }
    }
}
