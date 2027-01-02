import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ECADCore
import ECADManufacturing

// MARK: - Bottom panel host

struct BottomPanel: View {
    @ObservedObject var model: Workspace

    var body: some View {
        let shell = model.shell
        let tabs = model.supportedBottomTabs()
        let active = model.activeBottomTab
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    BottomTabButton(tab: tab, selected: active == tab, count: count(for: tab),
                                    alert: alert(for: tab)) {
                        shell.setBottomTab(tab)
                    }
                }
                Spacer(minLength: 4)
                HStack(spacing: 2) {
                    trailingControls(for: active)
                    PSIconButton(icon: "chevron.down", title: "Hide output panel") {
                        shell.togglePanel(.bottom)
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(height: 28)
            .background(Color(nsColor: PSColor.toolbar))
            PSHairline()
            content(for: active)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(nsColor: PSColor.panel))
    }

    private func count(for tab: BottomPanelTab) -> Int? {
        switch tab {
        case .erc: return ECADERC.check(model.ecad.snapshot).count
        case .drc: return model.pcb.issues.count
        case .build: return buildDiagnostics(model: model).count
        default: return nil
        }
    }
    private func alert(for tab: BottomPanelTab) -> Bool {
        if tab == .drc { return model.pcb.issues.contains { $0.severity == .error } }
        return false
    }

    @ViewBuilder private func trailingControls(for tab: BottomPanelTab) -> some View {
        switch tab {
        case .console, .build:
            PSIconButton(icon: "trash", title: "Clear output") { model.output = "" }
        case .simulation:
            PSIconButton(icon: "trash", title: "Clear simulation log") { model.simulationLog = [] }
        case .serial:
            PSIconButton(icon: "trash", title: "Clear serial output") { model.serial = "" }
        case .waveforms:
            PSIconButton(icon: "trash", title: "Clear waveform history", enabled: !model.waveformHistory.isEmpty) {
                model.waveformHistory = []
            }
        case .erc:
            EmptyView()
        case .drc:
            let issues = model.pcb.issues
            if !issues.isEmpty {
                let counts = Dictionary(grouping: issues, by: \.kind).mapValues(\.count)
                let kinds = ECADBoardIssueKind.allCases.filter { counts[$0] != nil }
                PSToolMenu(icon: "line.3.horizontal.decrease.circle",
                           title: model.pcb.issueFilter.map(\.title) ?? "All") {
                    Button("All (\(issues.count))") { model.pcb.issueFilter = nil }
                    ForEach(kinds, id: \.self) { kind in
                        Button("\(kind.title) (\(counts[kind] ?? 0))") { model.pcb.issueFilter = kind }
                    }
                }
                PSIconButton(icon: "doc.on.doc", title: "Copy DRC report") { copyDRCReport() }
            }
        case .manufacturing:
            EmptyView()
        }
    }

    private func copyDRCReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ECADBoardChecks.report(model.pcb.issues), forType: .string)
        model.pcb.status = model.pcb.issues.isEmpty ? "Copied clean DRC report" :
            "Copied DRC report · \(model.pcb.issues.count) issue\(model.pcb.issues.count == 1 ? "" : "s")"
    }

    @ViewBuilder private func content(for tab: BottomPanelTab) -> some View {
        switch tab {
        case .console: ConsolePanel(model: model)
        case .build: BuildPanel(model: model)
        case .erc: ERCPanel(model: model)
        case .drc: DRCPanel(model: model)
        case .simulation: SimulationLogPanel(model: model)
        case .waveforms: WaveformsPanel(model: model)
        case .serial: SerialPanel(model: model)
        case .manufacturing: ManufacturingPanel(model: model)
        }
    }
}

private struct BottomTabButton: View {
    let tab: BottomPanelTab
    let selected: Bool
    let count: Int?
    let alert: Bool
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: tab.icon).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(selected ? (alert ? Color.orange : Color.accentColor) : Color.secondary)
                Text(tab.title).font(.system(size: 10.5, weight: selected ? .semibold : .regular))
                if let count {
                    Text("\(count)")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background((alert ? Color.orange : Color.secondary).opacity(0.16), in: Capsule())
                        .foregroundStyle(alert ? Color.orange : Color.secondary)
                }
            }
            .padding(.horizontal, 8).frame(height: 23)
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .background(selected ? Color(nsColor: PSColor.panelRaised) : (hovered ? Color(nsColor: PSColor.hover) : Color.clear),
                        in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color(nsColor: PSColor.hairline) : Color.clear, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

// MARK: - Console

private struct ConsolePanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        ScrollView {
            Text(model.output.isEmpty ? "No console output." : model.output)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(model.output.isEmpty ? Color.secondary : Color.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .background(Color(nsColor: PSColor.canvas))
    }
}

// MARK: - Build

private struct BuildPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let diagnostics = buildDiagnostics(model: model)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !diagnostics.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(diagnostics) { diagnostic in
                            Button {
                                model.openDiagnostic(diagnostic.file, line: diagnostic.line)
                                if model.shell.workspace != .design { model.shell.selectWorkspace(.design) }
                            } label: {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: 10.5)).foregroundStyle(.orange).frame(width: 14)
                                    Text("\(diagnostic.file):\(diagnostic.line)")
                                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(PSColor.accent)
                                    Text(diagnostic.message)
                                        .font(.system(size: 11)).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3).padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                    PSHairline()
                }
                Text(model.output.isEmpty ? "No build output yet. Run the simulation to compile the sketch." : model.output)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(model.output.isEmpty ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }
}

// MARK: - ERC

private struct ERCPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let issues = ECADERC.check(model.ecad.snapshot)
        Group {
            if issues.isEmpty {
                PSEmptyState(icon: "checkmark.shield", title: "No electrical rule violations",
                             message: "ERC checks duplicate designators, unconnected pins, and shorted outputs.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(issues) { issue in
                            Button { navigate(issue) } label: {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: 10.5)).foregroundStyle(.orange).frame(width: 14)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(issue.message).font(.system(size: 11))
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        if let detail = detail(issue) {
                                            Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 3.5).padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }

    private func detail(_ issue: ECADIssue) -> String? {
        var parts: [String] = []
        if let id = issue.sheetID {
            let path = schematicSheetPath(id, in: model.ecad.document)
            if !path.isEmpty { parts.append("Sheet \(path)") }
        }
        if let pin = issue.pin {
            let ref = model.ecad.components.first(where: { $0.id == pin.componentID })?.designator ??
                String(pin.componentID.uuidString.prefix(6))
            parts.append("\(ref) pin \(pin.pinNumber)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func navigate(_ issue: ECADIssue) {
        let editor = model.schematic
        if let id = issue.sheetID, id != editor.sheet {
            editor.sheet = id
            editor.requestFit()
        }
        if let pin = issue.pin {
            editor.selectOnly(.pin(pin))
            model.ecad.select(.pin(pin), from: .schematic)
            editor.focusRequest += 1
        } else if issue.sheetID != nil {
            editor.clearSelection()
            model.ecad.select(nil, from: .schematic)
            editor.requestFit()
        }
        editor.status = issue.message
        model.revealEditor(.schematic)
    }
}

// MARK: - DRC

private struct DRCPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        let all = model.pcb.issues
        let filter = model.pcb.issueFilter
        let issues = filter.map { f in all.filter { $0.kind == f } } ?? all
        Group {
            if all.isEmpty {
                PSEmptyState(icon: "checkmark.shield", title: "Design rules clean",
                             message: "No clearance, width, annular-ring, hole-spacing, courtyard, keepout, or unrouted issues were found.")
            } else if issues.isEmpty {
                PSEmptyState(icon: "line.3.horizontal.decrease.circle", title: "No issues in this category",
                             message: "Choose All in the filter menu to see every DRC issue.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(issues) { issue in
                            Button { focus(issue) } label: {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: issue.kind.symbol)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(issue.severity == .error ? PSColor.danger : PSColor.warning)
                                        .frame(width: 14)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(issue.message).font(.system(size: 11))
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(detail(issue)).font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    PSBadge(text: issue.kind.title, color: issue.severity == .error ? PSColor.danger : PSColor.warning)
                                }
                                .padding(.vertical, 3.5).padding(.horizontal, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }

    private func detail(_ issue: ECADBoardIssue) -> String {
        var parts: [String] = []
        if let layer = issue.layer { parts.append(PCBLayerNaming.name(layer)) }
        if let p = issue.position { parts.append(String(format: "%.2f, %.2f mm", p.x, p.y)) }
        return parts.isEmpty ? issue.severity.rawValue.capitalized : parts.joined(separator: " · ")
    }

    private func focus(_ issue: ECADBoardIssue) {
        if let layer = issue.layer, layer.isCopper, model.pcb.draft == nil { model.pcb.layer = layer }
        if let p = issue.position { model.focusPCB(p) }
        model.pcb.status = issue.message
        model.revealEditor(.pcb)
    }
}

// MARK: - Simulation log

private struct SimulationLogPanel: View {
    @ObservedObject var model: Workspace
    var body: some View {
        Group {
            if model.simulationLog.isEmpty {
                PSEmptyState(icon: "waveform.path.ecg", title: "No simulation activity",
                             message: "Run, pause, and stop events are logged here with timestamps.")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(model.simulationLog.enumerated()), id: \.offset) { _, entry in
                            Text(entry)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.primary.opacity(0.86))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                }
            }
        }
        .background(Color(nsColor: PSColor.canvas))
    }
}

// MARK: - Waveforms

private struct WaveformsPanel: View {
    @ObservedObject var model: Workspace

    private static let palette: [Color] = [.accentColor, .orange, .green, .purple, .pink, .teal, .yellow, .red, .blue, .mint, .indigo, .brown]

    private var history: [[String: Double]] { model.waveformHistory }
    private var signalNames: [String] {
        var names = Set<String>()
        for frame in history { names.formUnion(frame.keys) }
        return names.sorted()
    }

    var body: some View {
        let frames = history
        let names = signalNames
        if frames.isEmpty {
            PSEmptyState(icon: "chart.xyaxis.line", title: "No waveform data",
                         message: "Run the simulation to record live brightness and pin levels. Up to 600 frames are kept.")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: PSColor.canvas))
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    ForEach(Array(names.enumerated()), id: \.offset) { index, name in
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 1).fill(Self.color(index)).frame(width: 9, height: 3)
                            Text(name).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                            Text(String(format: "%.2f", latest(name, in: frames)))
                                .font(.system(size: 10, design: .monospaced))
                        }
                    }
                    Spacer(minLength: 4)
                    Text("\(frames.count) frame\(frames.count == 1 ? "" : "s")")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 10).frame(height: 22)
                PSHairline()
                Canvas { context, size in
                    Self.draw(frames: frames, names: names, context: &context, size: size)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .background(Color(nsColor: PSColor.canvas))
        }
    }

    private func latest(_ name: String, in frames: [[String: Double]]) -> Double {
        for frame in frames.reversed() {
            if let value = frame[name] { return value }
        }
        return 0
    }

    private static func color(_ index: Int) -> Color { palette[index % palette.count] }

    private static func draw(frames: [[String: Double]], names: [String], context: inout GraphicsContext, size: CGSize) {
        guard size.width > 4, size.height > 4 else { return }
        for step in 0...4 {
            let y = CGFloat(step) / 4 * size.height
            var grid = Path()
            grid.move(to: CGPoint(x: 0, y: y))
            grid.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(grid, with: .color(Color(nsColor: PSColor.hairline)), lineWidth: step == 4 ? 0.8 : 0.4)
        }
        func point(_ index: Int, _ value: Double) -> CGPoint {
            let x = frames.count <= 1 ? size.width / 2 : CGFloat(index) / CGFloat(frames.count - 1) * size.width
            let clamped = min(1, max(0, value))
            return CGPoint(x: x, y: size.height - CGFloat(clamped) * size.height)
        }
        for (signalIndex, name) in names.enumerated() {
            var path = Path()
            var started = false
            var lastPoint: CGPoint?
            for (frameIndex, frame) in frames.enumerated() {
                guard let value = frame[name] else { started = false; continue }
                let p = point(frameIndex, value)
                if started { path.addLine(to: p) } else { path.move(to: p); started = true }
                lastPoint = p
            }
            let stroke = color(signalIndex)
            context.stroke(path, with: .color(stroke),
                           style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
            if frames.count == 1, let p = lastPoint {
                let dot = CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4)
                context.fill(Path(ellipseIn: dot), with: .color(stroke))
            }
        }
    }
}

// MARK: - Serial

private struct SerialPanel: View {
    @ObservedObject var model: Workspace
    @State private var input = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(model.serial.isEmpty ? (model.state == "Running" ? "Waiting for serial output…" : "No serial output yet. Run the simulation to open the serial port.") : model.serial)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(model.serial.isEmpty ? Color.secondary : Color.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
            }
            .background(Color(nsColor: PSColor.canvas))
            PSHairline()
            HStack(spacing: 6) {
                TextField("Send line to Arduino", text: $input)
                    .psField()
                    .onSubmit(send)
                Button("Send", action: send).controlSize(.small).disabled(model.state != "Running")
                Text(model.state == "Running" ? "Connected" : "Stopped")
                    .font(.system(size: 10)).foregroundStyle(model.state == "Running" ? PSColor.success : Color.secondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Color(nsColor: PSColor.panel))
        }
    }

    private func send() {
        model.sendSerial(input)
        input = ""
    }
}

// MARK: - Manufacturing

private struct ManufacturingPanel: View {
    @ObservedObject var model: Workspace
    @State private var exporting = false
    @State private var confirmation = false
    @State private var pendingFabrication = false

    private var rows: [ECADBOMRow] { ECADManufacturing.bom(model.ecad.document) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("Manufacturing").font(.system(size: 12, weight: .semibold))
                    Text("\(rows.reduce(0) { $0 + $1.quantity }) parts · \(rows.count) BOM line\(rows.count == 1 ? "" : "s") · \(model.ecad.document.board.copperLayers.count) copper layers")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    Spacer()
                    if exporting { ProgressView().controlSize(.mini) }
                }
                HStack(spacing: 6) {
                    PSLabelButton(title: "Fabrication Files…", icon: "shippingbox", enabled: !exporting) { requestFabrication() }
                    PSLabelButton(title: "BOM…", icon: "tablecells", enabled: !exporting) { runExport(fabrication: false) }
                    PSLabelButton(title: "USDZ…", icon: "cube", enabled: !exporting) { exportModel("usdz") }
                    PSLabelButton(title: "OBJ…", icon: "cube.transparent", enabled: !exporting) { exportModel("obj") }
                    Spacer()
                }
                if !model.manufacturingStatus.isEmpty {
                    Text(model.manufacturingStatus)
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !rows.isEmpty {
                    PSHairline()
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                        GridRow {
                            tableHeader("Designators")
                            tableHeader("Value")
                            tableHeader("Qty")
                            tableHeader("MPN")
                            tableHeader("Lifecycle")
                        }
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            GridRow {
                                cell(row.designators.joined(separator: ", "), mono: true)
                                cell(row.value)
                                cell("×\(row.quantity)", mono: true)
                                cell(row.mpn ?? "—", secondary: row.mpn == nil)
                                cell(row.lifecycle.rawValue.capitalized, secondary: row.lifecycle == .unknown)
                            }
                        }
                    }
                } else {
                    PSEmptyState(icon: "list.bullet.rectangle", title: "No components in the BOM",
                                 message: "Place components in the schematic to populate the bill of materials.")
                }
            }
            .padding(10)
        }
        .background(Color(nsColor: PSColor.canvas))
        .alert("Review manufacturing output", isPresented: $confirmation) {
            Button("Cancel", role: .cancel) { pendingFabrication = false }
            Button("Export review files") {
                if pendingFabrication { runExport(fabrication: true) }
                pendingFabrication = false
            }
        } message: {
            Text(ECADManufacturingExport.warningMessage(model.ecad.snapshot))
        }
    }

    private func tableHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9, weight: .semibold)).tracking(0.4).foregroundStyle(.secondary)
    }

    private func cell(_ text: String, mono: Bool = false, secondary: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 10.5, design: mono ? .monospaced : .default))
            .foregroundStyle(secondary ? Color.secondary : Color.primary)
            .lineLimit(1)
    }

    private func requestFabrication() {
        let snapshot = model.ecad.snapshot
        if ECADManufacturingExport.needsFabricationWarning(snapshot) {
            pendingFabrication = true
            confirmation = true
        } else {
            runExport(fabrication: true)
        }
    }

    private func runExport(fabrication: Bool) {
        guard !exporting else { return }
        let snapshot = model.ecad.snapshot
        exporting = true
        model.manufacturingStatus = "Preparing \(fabrication ? "fabrication" : "BOM") export…"
        Task {
            let result = await ECADManufacturingExport.promptAndRun(fabrication: fabrication, snapshot: snapshot)
            if let result {
                model.manufacturingStatus = result
            } else if model.manufacturingStatus.hasPrefix("Preparing") {
                model.manufacturingStatus = ""
            }
            exporting = false
        }
    }

    private func exportModel(_ ext: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CircuitMaker-board.\(ext)"
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.manufacturingStatus = "Exporting \(ext.uppercased())…"
        do {
            try ECADManufacturingExport.exportModel(ext, snapshot: model.ecad.snapshot, folder: model.folder, to: url)
            model.manufacturingStatus = "Exported \(url.lastPathComponent)."
        } catch {
            model.manufacturingStatus = "3D export failed: " + error.localizedDescription
        }
    }
}
