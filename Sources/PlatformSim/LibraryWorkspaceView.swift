import SwiftUI
import AppKit

/// Full-width Library document workspace: search, browse, inspect, and place
/// built-in and locally authored components without leaving the main window.
struct LibraryWorkspaceView: View {
    @ObservedObject var model: Workspace
    @State private var query = ""
    @State private var selection: LibrarySelection?

    private enum LibrarySelection: Hashable {
        case builtin(PartKind)
        case custom(String)
    }

    private var allBuiltIn: [PartKind] {
        PartKind.allCases.filter { $0 != .custom }
    }
    private var builtIn: [PartKind] {
        allBuiltIn.filter { matches($0.title) || matches($0.rawValue) }
    }
    private var custom: [ComponentDefinition] {
        model.customComponents.filter { matches($0.name) || matches($0.version) || matches($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            PSHairline()
            HStack(spacing: 0) {
                listPane
                    .frame(width: 292)
                PSVHairline()
                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "books.vertical").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text("Component Library").font(.system(size: 12, weight: .semibold))
            Text("\(allBuiltIn.count) built-in · \(model.customComponents.count) local")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
            Spacer()
            PSLabelButton(title: "New Component", icon: "plus.square") { model.editComponent() }
            PSToolMenu(icon: "tray.and.arrow.down", title: "Import", help: "Import components") {
                Button("KiCad / SnapEDA…") {
                    if let definition = model.importCAD() { model.editComponent(definition) }
                }
                Button("Component Package…") { model.importComponentPackage() }
            }
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(Color(nsColor: PSColor.toolbar))
    }

    // MARK: List

    private var listPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                PSSearchField(placeholder: "Search library", text: $query)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if builtIn.isEmpty && custom.isEmpty {
                        PSEmptyState(icon: "magnifyingglass", title: "No matches",
                                     message: "Try a different name or keyword.")
                    }
                    if !builtIn.isEmpty {
                        librarySectionHeader("Built-in", count: builtIn.count)
                        ForEach(builtIn, id: \.self) { kind in
                            libraryRow(.builtin(kind), icon: circuitIcon(for: kind), title: kind.title,
                                       subtitle: "Built-in part")
                        }
                    }
                    if !model.customComponents.isEmpty {
                        librarySectionHeader("Local Library", count: model.customComponents.count)
                        if custom.isEmpty {
                            Text("No local components match.")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .padding(.horizontal, 4).padding(.vertical, 3)
                        }
                        ForEach(custom, id: \.reference.hash) { definition in
                            libraryRow(.custom(definition.reference.hash),
                                       icon: "square.stack.3d.up",
                                       title: definition.name,
                                       subtitle: "v\(definition.version) · \(definition.pins.count) pins · \(definition.pads.count) pads")
                        }
                    }
                }
                .padding(8)
            }
            HStack(spacing: 5) {
                Image(systemName: "hand.draw").font(.system(size: 10)).foregroundStyle(.secondary)
                Text("Double-click to place on schematic · drag to canvas")
                    .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(height: 24)
            .background(Color(nsColor: PSColor.panel))
        }
        .background(Color(nsColor: PSColor.panel))
    }

    private func librarySectionHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold)).tracking(0.5)
                .foregroundStyle(.secondary)
            Text("\(count)").font(.system(size: 10)).foregroundStyle(.tertiary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
    }

    private func libraryRow(_ item: LibrarySelection, icon: String, title: String, subtitle: String) -> some View {
        let selected = selection == item
        return HStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                    .lineLimit(1).truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 9.5)).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 2)
        }
        .padding(.horizontal, 7).padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color(nsColor: PSColor.rowSelection) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selection = item
            place(item)
        }
        .onTapGesture {
            selection = item
        }
        .onDrag { dragProvider(item) } preview: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11))
                Text(title).font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
        }
        .help("Double-click or drag to place \(title) on the schematic")
        .contextMenu {
            Button("Place on Schematic") { place(item) }
            Button("Add to Circuit") { addToCircuit(item) }
            if case let .custom(hash) = item,
               let definition = model.customComponents.first(where: { $0.reference.hash == hash }) {
                Divider()
                Button("Edit in Builder…") { model.editComponent(definition) }
                Button("Export Package…") { model.exportComponent(definition) }
            }
            Divider()
            Button("Open Library Document") { model.showLibraryDocument() }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detailPane: some View {
        if let selection {
            switch selection {
            case let .builtin(kind):
                builtInDetail(kind)
            case let .custom(hash):
                if let definition = model.customComponents.first(where: { $0.reference.hash == hash }) {
                    customDetail(definition)
                } else {
                    PSEmptyState(icon: "questionmark.folder", title: "Component unavailable",
                                 message: "This local component is no longer in the library.")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            PSEmptyState(icon: "books.vertical", title: "Select a component",
                         message: "Choose a built-in part or a local library component to inspect its pins and pads, or drag it onto the canvas.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func builtInDetail(_ kind: PartKind) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                detailHeader(icon: circuitIcon(for: kind), title: kind.title,
                             subtitle: "Built-in component", badge: "Built-in")
                HStack(spacing: 6) {
                    PSLabelButton(title: "Place on Schematic", icon: AppWorkspace.schematic.icon) {
                        model.armSchematicPlacement(kind: kind)
                    }
                    PSLabelButton(title: "Add to Circuit", icon: "plus.square.on.square",
                                  enabled: !(kind == .uno && model.circuit.parts.contains { $0.kind == .uno })) {
                        model.add(kind)
                    }
                }
                PSHairline()
                PSInspectorSection(title: "About") {
                    Text(builtInDescription(kind))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PSInspectorSection(title: "Placement") {
                    detailLine("Symbol", "Bundled schematic symbol generated from the part definition")
                    detailLine("Footprint", "Bundled through-hole footprint")
                    let count = model.circuit.parts.filter { $0.kind == kind }.count
                    if count > 0 {
                        detailLine("In project", "\(count) placed on the circuit")
                    }
                }
                Text("Drag this part from the list onto the circuit or schematic canvas.")
                    .font(.system(size: 10.5)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .frame(maxWidth: 580, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func customDetail(_ definition: ComponentDefinition) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                detailHeader(icon: "square.stack.3d.up", title: definition.name,
                             subtitle: "Local library · v\(definition.version)", badge: "Local")
                HStack(spacing: 6) {
                    PSLabelButton(title: "Place on Schematic", icon: AppWorkspace.schematic.icon) {
                        model.armSchematicPlacement(definition: definition)
                    }
                    PSLabelButton(title: "Add to Circuit", icon: "plus.square.on.square") {
                        model.addCustom(definition)
                    }
                    PSLabelButton(title: "Edit in Builder", icon: "slider.horizontal.3") {
                        model.editComponent(definition)
                    }
                    PSLabelButton(title: "Export Package", icon: "square.and.arrow.up") {
                        model.exportComponent(definition)
                    }
                }
                PSHairline()
                VStack(alignment: .leading, spacing: 4) {
                    detailLine("Package ID", definition.id)
                    detailLine("Version", definition.version)
                    detailLine("Reference hash", String(definition.reference.hash.prefix(16)))
                    if !definition.author.isEmpty { detailLine("Author", definition.author) }
                    if !definition.source.isEmpty { detailLine("Source", definition.source) }
                    if !definition.license.isEmpty { detailLine("License", definition.license) }
                    detailLine("Symbol", "\(definition.pins.count) pin\(definition.pins.count == 1 ? "" : "s") · \(definition.graphics.count) graphic\(definition.graphics.count == 1 ? "" : "s")")
                    let holes = definition.holes?.count ?? 0
                    detailLine("Footprint", "\(definition.pads.count) pad\(definition.pads.count == 1 ? "" : "s")" + (holes > 0 ? " · \(holes) mechanical hole\(holes == 1 ? "" : "s")" : ""))
                }
                if definition.spice != nil || !definition.script.isEmpty {
                    PSBadge(text: definition.spice != nil ? "SPICE model + simulation script" : "Simulation script",
                            color: PSColor.accent)
                }
                PSHairline()
                PSInspectorSection(title: "Pins", trailing: "\(definition.pins.count)") {
                    if definition.pins.isEmpty {
                        Text("No pins defined.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(definition.pins.enumerated()), id: \.offset) { _, pin in
                        HStack(spacing: 8) {
                            Text(pin.number)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .frame(minWidth: 24, alignment: .leading)
                            Text(pin.name).font(.system(size: 11)).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(pin.electrical).font(.system(size: 10)).foregroundStyle(.secondary)
                            if pin.length > 0 {
                                Text(String(format: "%.1f mm", pin.length))
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
                PSHairline()
                PSInspectorSection(title: "Pads", trailing: "\(definition.pads.count)") {
                    if definition.pads.isEmpty {
                        Text("No footprint pads defined.").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    ForEach(Array(definition.pads.enumerated()), id: \.offset) { _, pad in
                        HStack(spacing: 8) {
                            Text(pad.number)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .frame(minWidth: 24, alignment: .leading)
                            Text(pad.shape).font(.system(size: 10)).foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            Text(String(format: "%.2f × %.2f mm", pad.width, pad.height))
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                            if let drill = pad.drill {
                                Text(String(format: "⌀%.2f", drill))
                                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detailHeader(icon: String, title: String, subtitle: String, badge: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 46, height: 46)
                .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    PSBadge(text: badge)
                }
                Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func detailLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .frame(width: 106, alignment: .leading)
            Text(value)
                .font(.system(size: 11))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: Actions

    private func place(_ item: LibrarySelection) {
        switch item {
        case let .builtin(kind):
            model.armSchematicPlacement(kind: kind)
        case let .custom(hash):
            guard let definition = model.customComponents.first(where: { $0.reference.hash == hash }) else { return }
            model.armSchematicPlacement(definition: definition)
        }
    }

    private func addToCircuit(_ item: LibrarySelection) {
        switch item {
        case let .builtin(kind):
            model.add(kind)
        case let .custom(hash):
            guard let definition = model.customComponents.first(where: { $0.reference.hash == hash }) else { return }
            model.addCustom(definition)
        }
    }

    private func dragProvider(_ item: LibrarySelection) -> NSItemProvider {
        switch item {
        case let .builtin(kind):
            return ComponentDrag.provider(kind)
        case let .custom(hash):
            if let definition = model.customComponents.first(where: { $0.reference.hash == hash }) {
                return ComponentDrag.provider(reference: definition.reference)
            }
            return NSItemProvider()
        }
    }

    private func matches(_ text: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || text.localizedCaseInsensitiveContains(q)
    }

    private func builtInDescription(_ kind: PartKind) -> String {
        switch kind {
        case .uno: return "ATmega328P-based Arduino Uno board. Runs compiled Arduino sketches in the simulator and provides the digital, analog, and power pins used by the breadboard."
        case .led: return "Two-pin light-emitting diode. Brightness follows the simulated pin level."
        case .resistor: return "Two-pin resistor used for current limiting, dividers, and pull-up or pull-down networks."
        case .button: return "Momentary push button that connects its two terminals while pressed."
        case .relay: return "Relay breakout module with coil supply pins and a switched contact."
        case .buzzer: return "Piezo buzzer driven by a simulated pin level; can play tones when audio is enabled."
        case .pot: return "Three-terminal potentiometer that wipes a variable voltage for analog inputs."
        case .rgb: return "Four-pin common-cathode RGB LED with individual red, green, and blue channels."
        case .breadboard: return "Solderless breadboard with connected terminal strips and power rails for prototyping."
        case .power: return "Power port that marks a supply net on the breadboard canvas."
        case .ground: return "Ground reference port for the breadboard canvas."
        case .custom: return "A user-authored library component."
        }
    }
}

/// Inspector for the Library document workspace.
struct LibraryInspector: View {
    @ObservedObject var model: Workspace

    private var builtInCount: Int { PartKind.allCases.filter { $0 != .custom }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PSSectionTitle(title: "Inspector", trailing: "Library")
                Text("Component Library").font(.system(size: 11.5, weight: .medium))
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PSInspectorSection(title: "Summary") {
                        summaryRow("Built-in parts", "\(builtInCount)")
                        summaryRow("Local components", "\(model.customComponents.count)")
                        summaryRow("Project parts", "\(model.circuit.parts.count)")
                        summaryRow("ECAD components", "\(model.ecad.components.count)")
                    }
                    PSHairline()
                    PSInspectorSection(title: "Add & Import") {
                        actionRow("New Component…", icon: "plus.square") { model.editComponent() }
                        actionRow("KiCad / SnapEDA…", icon: "tray.and.arrow.down") {
                            if let definition = model.importCAD() { model.editComponent(definition) }
                        }
                        actionRow("Component Package…", icon: "shippingbox") { model.importComponentPackage() }
                    }
                    PSHairline()
                    PSInspectorSection(title: "Local library", trailing: "\(model.customComponents.count)") {
                        if model.customComponents.isEmpty {
                            Text("No local components yet. Create one in the Component Builder or import a KiCad/SnapEDA symbol.")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            ForEach(model.customComponents, id: \.reference.hash) { definition in
                                HStack(spacing: 4) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(definition.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                                        Text("v\(definition.version) · \(definition.pins.count) pins")
                                            .font(.system(size: 9.5)).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 2)
                                    PSIconButton(icon: "slider.horizontal.3", title: "Edit \(definition.name) in Builder") {
                                        model.editComponent(definition)
                                    }
                                    PSIconButton(icon: "square.and.arrow.up", title: "Export \(definition.name) package") {
                                        model.exportComponent(definition)
                                    }
                                }
                            }
                        }
                    }
                    PSHairline()
                    PSInspectorSection(title: "Tips") {
                        Text("Click a part to inspect it. Double-click to arm schematic placement, or drag it onto the circuit or schematic canvas.")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
    }

    private func summaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.system(size: 11, weight: .medium, design: .monospaced))
        }
    }

    private func actionRow(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        PSLabelButton(title: title, icon: icon, action: action)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
