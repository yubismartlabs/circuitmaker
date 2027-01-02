import SwiftUI
import AppKit

// MARK: - Shared helpers

struct BuildDiagnostic: Hashable, Identifiable {
    var file: String
    var line: Int
    var message: String
    var id: String { "\(file):\(line):\(message)" }
}

@MainActor
func buildDiagnostics(model: Workspace) -> [BuildDiagnostic] {
    var found: [BuildDiagnostic] = []
    for line in model.output.split(separator: "\n") {
        for file in model.files.keys {
            guard let range = line.range(of: file + ":") else { continue }
            let rest = line[range.upperBound...].split(separator: ":", maxSplits: 2)
            guard rest.count == 3, let number = Int(rest[0]) else { continue }
            let item = BuildDiagnostic(file: file, line: number, message: String(rest[2]).trimmingCharacters(in: .whitespaces))
            if !found.contains(item) { found.append(item) }
        }
    }
    return found
}

func circuitIcon(for kind: PartKind) -> String {
    switch kind {
    case .uno: return "cpu"
    case .led, .rgb: return "lightbulb"
    case .button: return "button.programmable"
    case .buzzer: return "speaker.wave.2"
    case .breadboard: return "square.grid.3x3"
    case .pot: return "dial.medium"
    case .ground: return "arrow.down.to.line"
    default: return "bolt"
    }
}

// MARK: - Design workspace

struct DesignWorkspaceView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if model.pcbMode {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(.orange)
                    Text("Legacy PCB Editor").font(.system(size: 11.5, weight: .semibold))
                    Text("Classic circuit-to-PCB tools inside Design.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Spacer()
                    PSLabelButton(title: "Return to Circuit", icon: "arrow.uturn.backward") { model.pcbMode = false }
                    PSLabelButton(title: "Open PCB Layout", icon: "square.stack.3d.up") {
                        model.pcbMode = false
                        model.revealEditor(.pcb)
                    }
                }
                .padding(.horizontal, 10).frame(height: 30)
                .background(Color(nsColor: PSColor.toolbar))
                PSHairline()
                PCBWorkspace(model: model)
            }
        } else {
            DesignCircuitWorkspace(model: model)
        }
    }
}

struct DesignCircuitWorkspace: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            if model.layout == "Code" {
                DesignCodeEditorPanel(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.layout == "Circuit" {
                DesignCircuitCanvasPanel(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    DesignCircuitCanvasPanel(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    PSVHairline()
                    DesignCodeEditorPanel(model: model)
                        .frame(minWidth: 280, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }
}

struct DesignCircuitCanvasPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        CircuitCanvas(model: model)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: PSColor.canvas))
            .overlay {
                if model.circuit.parts.isEmpty && model.mode != "Wire" {
                    PSWorkspacePrompt(icon: "square.grid.2x2", title: "Start your circuit",
                                      message: "Place a component on the breadboard, or open the Library to browse parts and templates.") {
                        VStack(spacing: 4) {
                            PSToolMenu(icon: "plus.square.on.square", title: "Place Component") {
                                ForEach(PartKind.allCases.filter { $0 != .custom }, id: \.self) { kind in
                                    Button(kind.title) { model.add(kind) }
                                }
                                if !model.customComponents.isEmpty {
                                    Divider()
                                    ForEach(model.customComponents, id: \.reference.hash) { definition in
                                        Button(definition.name) { model.addCustom(definition) }
                                    }
                                }
                            }
                            HStack(spacing: 6) {
                                PSLabelButton(title: "Open Library", icon: AppWorkspace.library.icon) {
                                    model.showLibraryDocument()
                                }
                                PSLabelButton(title: "Open Schematic", icon: AppWorkspace.schematic.icon) {
                                    model.openWorkspace(.schematic)
                                }
                            }
                        }
                    }
                }
            }
    }
}

struct DesignCodeEditorPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                PSToolMenu(icon: "doc.text", title: model.selectedFile) {
                    ForEach(model.files.keys.sorted(), id: \.self) { file in
                        Button(file) { model.selectedFile = file }
                    }
                    Divider()
                    Button("New File…") { model.newFile() }
                }
                Spacer()
                Text("Arduino C++").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(Color(nsColor: PSColor.toolbar))
            PSHairline()
            if let line = model.diagnosticLine {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(.orange)
                    Text("Diagnostic in \(model.selectedFile), line \(line)").font(.system(size: 10.5))
                    Spacer()
                    Button("Dismiss") { model.diagnosticLine = nil }
                        .buttonStyle(.plain).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8).frame(height: 24)
                .background(Color.orange.opacity(0.12))
                PSHairline()
            }
            CodeEditor(text: model.files[model.selectedFile] ?? "", file: model.selectedFile) {
                model.codeChanged($0, file: model.selectedFile)
            }
            .id(model.selectedFile)
            .overlay(alignment: .topLeading) {
                if (model.files[model.selectedFile] ?? "").isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("// Start your Arduino sketch here.")
                        Text("// Add parts, then run the simulation.")
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.secondary.opacity(0.65))
                    .padding(.leading, 56)
                    .padding(.top, 12)
                    .allowsHitTesting(false)
                }
            }
        }
        .background(Color(nsColor: PSColor.panel))
    }
}

// MARK: - Design inspector

struct DesignInspector: View {
    @ObservedObject var model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PSSectionTitle(title: "Inspector", trailing: "Design")
                Text(model.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let part = model.circuit.parts.first(where: { $0.id == model.selection }) {
                        partSection(part)
                    } else if let wire = model.circuit.wires.first(where: { $0.id == model.selection }) {
                        wireSection(wire)
                    } else {
                        overviewSection
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
    }

    private var overviewSection: some View {
        PSInspectorSection(title: "Circuit") {
            Text("Nothing selected").font(.system(size: 12, weight: .medium))
            Text("Select a part or wire on the breadboard or schematic to edit its properties, or drag parts from the Library.")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                stat("Parts", "\(model.circuit.parts.count)")
                stat("Wires", "\(model.circuit.wires.count)")
                stat("Files", "\(model.files.count)")
            }
            if !model.canSimulate {
                Text(model.simulationUnavailableReason)
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 14, weight: .semibold, design: .rounded))
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func partSection(_ part: Part) -> some View {
        PSInspectorSection(title: "Part") {
            HStack(spacing: 6) {
                Image(systemName: circuitIcon(for: part.kind)).foregroundStyle(.secondary)
                Text(part.title).font(.system(size: 13, weight: .semibold))
            }
            if let ref = model.circuit.designators[part.id] {
                Button("\(ref) · Rename…") { model.renameReference(part.id) }.controlSize(.small)
            }
        }
        if part.kind == .resistor {
            PSInspectorSection(title: "Value") {
                Stepper("\(Int(part.value)) Ω", value: valueBinding(part.id), in: 1...1_000_000, step: 10)
                    .font(.system(size: 11.5))
            }
        }
        if part.kind == .pot {
            PSInspectorSection(title: "Position") {
                Text("\(Int(part.value))%").font(.system(size: 11, design: .monospaced))
                Slider(value: valueBinding(part.id), in: 0...100)
            }
        }
        if part.kind == .power {
            PSInspectorSection(title: "Supply") {
                Text("\(part.value == 5 ? "5 V" : "3.3 V")").font(.system(size: 11))
                Button("Toggle 5 V / 3.3 V") {
                    model.change { doc in
                        if let i = doc.parts.firstIndex(where: { $0.id == part.id }) {
                            doc.parts[i].value = part.value == 5 ? 3.3 : 5
                        }
                    }
                }.controlSize(.small)
            }
        }
        if part.kind == .relay {
            PSInspectorSection(title: "Relay") {
                Toggle("Active low", isOn: Binding(get: { part.inverted }, set: { value in
                    model.change { doc in
                        if let i = doc.parts.firstIndex(where: { $0.id == part.id }) { doc.parts[i].inverted = value }
                    }
                })).toggleStyle(.checkbox).font(.system(size: 11))
            }
        }
        HStack(spacing: 4) {
            PSLabelButton(title: "Rotate", icon: "rotate.right") { model.rotateSelection() }
            if part.kind != .uno { PSLabelButton(title: "Duplicate", icon: "plus.square.on.square") { model.duplicateSelection() } }
            PSLabelButton(title: "Delete", icon: "trash", tint: PSColor.danger) { model.deleteSelection() }
        }
    }

    @ViewBuilder private func wireSection(_ wire: Wire) -> some View {
        PSInspectorSection(title: "Wire") {
            Text(model.endpointTitle(wire.from)).font(.system(size: 11)).lineLimit(2)
            Image(systemName: "arrow.down").font(.system(size: 10)).foregroundStyle(.secondary)
            Text(model.endpointTitle(wire.to)).font(.system(size: 11)).lineLimit(2)
        }
        PSInspectorSection(title: "Color") {
            HStack(spacing: 5) {
                ForEach(["orange", "red", "black", "green", "blue"], id: \.self) { color in
                    Button {
                        model.updateWireColor(wire.id, color: color)
                    } label: {
                        Circle().fill(wireSwatch(color)).frame(width: 14, height: 14)
                            .overlay(Circle().stroke(wire.color == color ? Color.accentColor : Color.black.opacity(0.2), lineWidth: wire.color == color ? 2 : 0.5))
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help(color.capitalized)
                }
            }
        }
        HStack(spacing: 4) {
            PSLabelButton(title: "Start", icon: "arrow.uturn.left") { model.reconnectWire(wire.id, start: true) }
            PSLabelButton(title: "End", icon: "arrow.uturn.right") { model.reconnectWire(wire.id, start: false) }
            PSLabelButton(title: "Auto", icon: "wand.and.stars") { model.autoRoute(wire.id) }
        }
        PSLabelButton(title: "Delete Wire", icon: "trash", tint: PSColor.danger) { model.deleteSelection() }
    }

    private func wireSwatch(_ name: String) -> Color {
        switch name {
        case "orange": return .orange
        case "red": return .red
        case "black": return Color(nsColor: .black)
        case "green": return .green
        case "blue": return .blue
        default: return .orange
        }
    }

    private func valueBinding(_ id: String) -> Binding<Double> {
        Binding(get: { model.circuit.parts.first(where: { $0.id == id })?.value ?? 0 }, set: { value in
            model.change { doc in
                if let i = doc.parts.firstIndex(where: { $0.id == id }) { doc.parts[i].value = value }
            }
        })
    }
}

// MARK: - Simulation workspace

struct SimulationWorkspaceView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        if model.canSimulate {
            CircuitCanvas(model: model)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topTrailing) {
                    if model.simulationProbeVisible {
                        SimulationProbeOverlay(model: model).padding(12)
                    }
                }
                .background(Color(nsColor: PSColor.canvas))
        } else {
            PSEmptyState(icon: AppWorkspace.simulation.icon,
                         title: "Simulation unavailable",
                         message: model.simulationUnavailableReason)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: PSColor.canvas))
        }
    }
}

/// Live probe overlay showing real simulation levels over the circuit canvas.
struct SimulationProbeOverlay: View {
    @ObservedObject var model: Workspace

    private var rows: [(key: String, label: String, value: Double)] {
        model.levels.keys.sorted().map { key in
            (key, probeLabel(key), min(1, max(0, model.levels[key] ?? 0)))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "scope").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(PSColor.accent)
                Text("Probe").font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 8)
                Circle().fill(model.state == "Running" ? PSColor.success : Color.secondary).frame(width: 6, height: 6)
                Text(model.state).font(.system(size: 9.5)).foregroundStyle(.secondary)
                Button { model.simulationProbeVisible = false } label: {
                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Hide probe overlay")
            }
            if rows.isEmpty {
                Text(model.state == "Running" ? "Waiting for live levels…" : "Run the simulation to probe live levels.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .frame(width: 190, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(rows.prefix(12).enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        Text(row.label)
                            .font(.system(size: 10, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle)
                            .frame(width: 82, alignment: .leading)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color(nsColor: PSColor.well))
                                Capsule().fill(row.value > 0.02 ? Color.accentColor : Color.secondary.opacity(0.35))
                                    .frame(width: max(2, geo.size.width * row.value))
                            }
                        }
                        .frame(height: 5)
                        Text(String(format: "%.2f", row.value))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                if rows.count > 12 {
                    Text("+ \(rows.count - 12) more levels").font(.system(size: 9.5)).foregroundStyle(.secondary)
                }
            }
        }
        .padding(9)
        .frame(width: 230)
        .background(Color(nsColor: PSColor.panel).opacity(0.96), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
    }

    private func probeLabel(_ key: String) -> String {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        let id = parts[0]
        if let part = model.circuit.parts.first(where: { $0.id == id }) {
            let ref = model.circuit.designators[id] ?? part.kind.title
            return parts.count > 1 ? "\(ref):\(parts[1])" : ref
        }
        return key
    }
}

struct SimulationInspector: View {
    @ObservedObject var model: Workspace
    @State private var serialInput = ""

    var body: some View {
        if model.canSimulate {
            inspectorContent
        } else {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    PSSectionTitle(title: "Inspector", trailing: "Simulation")
                    Text(model.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
                PSHairline()
                PSEmptyState(icon: AppWorkspace.simulation.icon, title: "Simulation unavailable",
                             message: model.simulationUnavailableReason)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .psInspectorBackground()
        }
    }

    private var inspectorContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                PSSectionTitle(title: "Inspector", trailing: "Simulation")
                Text(model.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 7)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PSInspectorSection(title: "State") {
                        HStack(spacing: 6) {
                            Circle().fill(model.state == "Running" ? PSColor.success : (model.state == "Paused" ? PSColor.warning : Color.secondary))
                                .frame(width: 8, height: 8)
                            Text(model.state).font(.system(size: 12.5, weight: .semibold))
                            if model.stale { PSBadge(text: "Stale", color: .orange) }
                        }
                        Text(model.toolStatus).font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    PSHairline()
                    levelSection
                    PSHairline()
                    PSInspectorSection(title: "Warnings", trailing: model.warnings.isEmpty ? "None" : "\(model.warnings.count)") {
                        if model.warnings.isEmpty {
                            Text("No circuit warnings.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        } else {
                            ForEach(model.warnings, id: \.self) { warning in
                                HStack(alignment: .top, spacing: 5) {
                                    Image(systemName: "exclamationmark.triangle").font(.system(size: 10)).foregroundStyle(.orange)
                                    Text(warning).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    PSHairline()
                    PSInspectorSection(title: "Serial", trailing: model.state == "Running" ? "Live" : "Idle") {
                        Text(model.serial.isEmpty ? "No serial output yet." : tailLines(model.serial, count: 6))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 4) {
                            TextField("Send line", text: $serialInput)
                                .psField()
                                .onSubmit(send)
                            Button("Send", action: send).controlSize(.small).disabled(model.state != "Running")
                        }
                        Button("Open Serial Panel") {
                            model.shell.updateLayout { $0.bottomVisible = true; $0.bottomTab = BottomPanelTab.serial.rawValue }
                        }.controlSize(.small)
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
    }

    private var levelSection: some View {
        PSInspectorSection(title: "Levels", trailing: model.levels.isEmpty ? "" : "\(model.levels.count)") {
            if model.levels.isEmpty {
                Text("No live levels. Start the simulation to watch LED brightness and pin states.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(model.levels.keys.sorted(), id: \.self) { key in
                    let value = model.levels[key] ?? 0
                    HStack(spacing: 6) {
                        Text(key).font(.system(size: 10.5, design: .monospaced)).lineLimit(1).frame(width: 62, alignment: .leading)
                        ProgressView(value: min(1, max(0, value))).controlSize(.small)
                        Text(String(format: "%.2f", value)).font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func tailLines(_ text: String, count: Int) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).suffix(count).joined(separator: "\n")
    }

    private func send() {
        model.sendSerial(serialInput)
        serialInput = ""
    }
}
