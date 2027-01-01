import SwiftUI
import AppKit
import SceneKit
import UniformTypeIdentifiers
import Observation
import ECADCore
import ECADManufacturing

// MARK: - Shared manufacturing export helpers

@MainActor enum ECADManufacturingExport {
    static func needsFabricationWarning(_ snapshot: ECADSnapshot) -> Bool {
        !ECADBoardChecks.check(snapshot).isEmpty || !snapshot.unplacedComponents.isEmpty || !snapshot.document.pours.isEmpty
    }

    static func warningMessage(_ snapshot: ECADSnapshot) -> String {
        "The board has \(ECADBoardChecks.check(snapshot).count) current design-rule issues, \(snapshot.unplacedComponents.count) unplaced components and \(snapshot.document.pours.count) pours. Pour geometry is a raster preview. Review all files independently before fabrication."
    }

    /// Writes fabrication or BOM files off the main thread and moves the staged folder into place.
    static func run(fabrication: Bool, snapshot: ECADSnapshot, parent: URL) async throws -> URL {
        let base = fabrication ? "Fabrication" : "BOM"
        let target = parent.appendingPathComponent(base + "-" + UUID().uuidString.prefix(8), isDirectory: true)
        try await Task.detached(priority: .userInitiated) {
            let files = try fabrication ? ECADManufacturing.fabricationFiles(snapshot) : ECADManufacturing.bomFiles(snapshot.document)
            let fm = FileManager.default
            let staging = parent.appendingPathComponent(".circuitmaker-" + UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: staging, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: staging) }
            for (name, data) in files { try data.write(to: staging.appendingPathComponent(name), options: .atomic) }
            try fm.moveItem(at: staging, to: target)
        }.value
        return target
    }

    static func exportModel(_ ext: String, snapshot: ECADSnapshot, folder: URL?, to url: URL) throws {
        let fresh = ECADBoardScene(snapshot: snapshot, projectFolder: folder)
        try fresh.export(to: url)
    }

    @discardableResult
    static func promptAndRun(fabrication: Bool, snapshot: ECADSnapshot) async -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let parent = panel.url else { return nil }
        do {
            let target = try await run(fabrication: fabrication, snapshot: snapshot, parent: parent)
            return "Exported to \(target.path)"
        } catch {
            return "Export failed: " + error.localizedDescription
        }
    }
}

// MARK: - 3D state

enum BoardCameraMode: String, CaseIterable, Identifiable {
    case orbit = "Orbit", pan = "Pan"
    var id: String { rawValue }
}

@Observable @MainActor final class Board3DState {
    var graph: ECADBoardScene?
    var enclosureURL: URL?
    var enclosurePosition = ECADVector3()
    var enclosureRotation = ECADVector3()
    var collisions = Set<UUID>()
    var focusRequest = 0
    var resetRequest = 0
    var zoomRequest = 0
    var cameraMode = BoardCameraMode.orbit
    var sectionView = false
    var sectionHeight = 3.0
    var orientation = ECADBoardOrientation.iso
    var orthographic = false
    var showCopper = true
    var showComponents = true
    var showSilk = true
    var editing: ECADComponent?
    var status = "Drag to orbit, scroll to zoom, click a component to cross-probe."
    var exportAlert = false
    var pendingFabrication = false
    var exporting = false
    var inspectorTab = "BOM"

    private var builtDocument: ECADDocument?

    func resetForDocument() {
        graph = nil
        builtDocument = nil
        collisions = []
        enclosureURL = nil
        enclosurePosition = ECADVector3()
        enclosureRotation = ECADVector3()
        editing = nil
        cameraMode = .orbit
        sectionView = false
        zoomRequest = 0
        status = "Drag to orbit, scroll to zoom, click a component to cross-probe."
    }

    func setCameraMode(_ mode: BoardCameraMode) {
        cameraMode = mode
        status = mode == .orbit
            ? "Orbit: drag to rotate, scroll to zoom, click a component to cross-probe."
            : "Pan: drag to move the view, scroll to zoom, click a component to cross-probe."
    }
    func zoomIn() { zoomRequest += 1 }
    func zoomOut() { zoomRequest -= 1 }
    func toggleSectionView() {
        sectionView.toggle()
        status = sectionView ? String(format: "Section view at %.1f mm", sectionHeight) : "Section view off."
    }
    func setSectionHeight(_ value: Double) {
        sectionHeight = min(30, max(0.2, value))
        if sectionView { status = String(format: "Section view at %.1f mm", sectionHeight) }
    }

    func rebuild(store: ECADProjectStore, folder: URL?) {
        let document = store.document
        guard builtDocument != document || graph == nil else { return }
        builtDocument = document
        let next = ECADBoardScene(snapshot: store.snapshot, projectFolder: folder)
        if let url = enclosureURL {
            do { try next.loadEnclosure(url); position(next) }
            catch { status = error.localizedDescription }
        }
        collisions = next.collisions()
        graph = next
    }

    func position(_ graph: ECADBoardScene) {
        let p = enclosurePosition, r = enclosureRotation, k = Float.pi / 180
        graph.positionEnclosure(SCNVector3(p.x, p.y, p.z), rotation: SCNVector3(r.x * k, r.y * k, r.z * k))
    }

    func alignEnclosure() {
        guard let graph else { return }
        position(graph)
        collisions = graph.collisions()
        status = "Enclosure alignment updated."
    }

    func chooseEnclosure() {
        guard let graph else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["usdz", "obj"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try graph.loadEnclosure(url)
            enclosureURL = url
            position(graph)
            collisions = graph.collisions()
            inspectorTab = "Mechanical"
            status = "Enclosure loaded."
        } catch { status = error.localizedDescription }
    }

    func clearEnclosure() {
        enclosureURL = nil
        graph?.removeEnclosure()
        collisions = []
        status = "Enclosure removed."
    }

    func setOrientation(_ value: ECADBoardOrientation) {
        orientation = value
        resetRequest += 1
    }

    func fit() {
        orientation = .iso
        resetRequest += 1
    }

    func requestFabrication(model: Workspace) {
        let snapshot = model.ecad.snapshot
        if ECADManufacturingExport.needsFabricationWarning(snapshot) {
            pendingFabrication = true
            exportAlert = true
        } else {
            exportFiles(fabrication: true, model: model)
        }
    }

    func exportFiles(fabrication: Bool, model: Workspace) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let snapshot = model.ecad.snapshot
        exporting = true
        status = "Preparing export…"
        Task {
            do {
                let target = try await ECADManufacturingExport.run(fabrication: fabrication, snapshot: snapshot, parent: parent)
                status = "Exported to \(target.path)"
                model.manufacturingStatus = status
            } catch { status = "Export failed: " + error.localizedDescription }
            exporting = false
        }
    }

    func exportModel(_ ext: String, model: Workspace) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "CircuitMaker-board.\(ext)"
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try ECADManufacturingExport.exportModel(ext, snapshot: model.ecad.snapshot, folder: model.folder, to: url)
            status = "Exported \(url.lastPathComponent)."
        } catch { status = "3D export failed: " + error.localizedDescription }
    }
}

// MARK: - SceneKit canvas

private final class BoardSceneView: SCNView {
    var pick: ((SCNNode) -> Void)?
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if let hit = hitTest(p, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first { pick?(hit.node) }
        super.mouseDown(with: event)
    }
}

private struct BoardSceneCanvas: NSViewRepresentable {
    var graph: ECADBoardScene
    var store: ECADProjectStore
    var collisions: Set<UUID>
    var probe: ECADProbe?
    var focusRequest: Int
    var resetRequest: Int
    var orientation: ECADBoardOrientation
    var orthographic: Bool
    var copper: Bool
    var components: Bool
    var silk: Bool
    var cameraMode: BoardCameraMode
    var zoomRequest: Int
    var sectionView: Bool
    var sectionHeight: Double
    final class Coordinator {
        var graph: ECADBoardScene?; var focus = 0; var reset = 0
        var zoom = 0; var sectionApplied = false; var sectionHeight = -1.0
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> BoardSceneView {
        let v = BoardSceneView(); v.allowsCameraControl = true; v.autoenablesDefaultLighting = true
        v.backgroundColor = NSColor(calibratedWhite: 0.09, alpha: 1)
        v.defaultCameraController.interactionMode = .orbitTurntable
        return v
    }
    func updateNSView(_ v: BoardSceneView, context: Context) {
        let c = context.coordinator
        if c.graph !== graph {
            v.scene = graph.scene
            v.pointOfView = graph.scene.rootNode.childNode(withName: "ECADCamera", recursively: false)
            c.graph = graph
            c.sectionApplied = false
            c.sectionHeight = -1
            if c.zoom == 0 { c.zoom = zoomRequest }
        }
        v.defaultCameraController.interactionMode = cameraMode == .pan ? .pan : .orbitTurntable
        v.pick = { node in
            guard let (id, net) = graph.target(for: node) else { store.select(nil, from: .board3D); return }
            if let id { store.select(.component(id), from: .board3D) }
            else if let net { store.select(.net(net), from: .board3D) }
        }
        graph.highlight(probe, collisions: collisions)
        graph.visibility(copper: copper, components: components, silk: silk)
        if c.reset != resetRequest {
            graph.orient(orientation, orthographic: orthographic, view: v)
            c.reset = resetRequest
        }
        if c.focus != focusRequest, let p = probe?.pcbCenter {
            graph.focus(p, view: v); c.focus = focusRequest
        }
        if c.zoom != zoomRequest {
            let delta = zoomRequest - c.zoom
            c.zoom = zoomRequest
            graph.zoom(delta: Double(delta), view: v)
        }
        if c.sectionApplied != sectionView || (sectionView && c.sectionHeight != sectionHeight) {
            c.sectionApplied = sectionView
            c.sectionHeight = sectionHeight
            graph.applySection(enabled: sectionView, cutY: Float(sectionHeight))
            if sectionView { v.setNeedsDisplay(v.bounds) }
        }
    }
}

// MARK: - Workspace views

struct Board3DContextBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        @Bindable var state = model.board3D
        PSContextBar(spacing: 5, verticalPadding: 5) {
                PSSectionTitle(title: "Navigate").fixedSize()
                PSLabelButton(title: "Orbit", icon: "rotate.3d", selected: state.cameraMode == .orbit) { state.setCameraMode(.orbit) }
                PSLabelButton(title: "Pan", icon: "hand.draw", selected: state.cameraMode == .pan) { state.setCameraMode(.pan) }
                PSIconButton(icon: "minus.magnifyingglass", title: "Zoom out") { state.zoomOut() }
                PSIconButton(icon: "plus.magnifyingglass", title: "Zoom in") { state.zoomIn() }
                PSLabelButton(title: "Fit", icon: "arrow.up.left.and.arrow.down.right") { state.fit() }
                PSIconButton(icon: "scope", title: "Focus selection", enabled: selectedID != nil) { state.focusRequest += 1 }
                PSVDivider()
                PSSectionTitle(title: "View").fixedSize()
                ForEach(ECADBoardOrientation.allCases, id: \.self) { view in
                    PSIconButton(icon: view == .iso ? "cube" : (view == .top ? "square" : "square.stack"),
                                 title: view.rawValue, selected: state.orientation == view) {
                        state.setOrientation(view)
                    }
                }
                PSIconButton(icon: "viewfinder", title: "Orthographic projection", selected: state.orthographic) {
                    state.orthographic.toggle(); state.resetRequest += 1
                }
                PSLabelButton(title: "Section", icon: "square.split.1x2", selected: state.sectionView) { state.toggleSectionView() }
                if state.sectionView {
                    PSToolMenu(icon: "ruler", title: String(format: "%.1f mm", state.sectionHeight)) {
                        ForEach([1.0, 2.0, 3.0, 5.0, 8.0, 12.0], id: \.self) { height in
                            Button(String(format: "Cut at %.1f mm", height)) { state.setSectionHeight(height) }
                        }
                    }
                }
                PSVDivider()
                PSSectionTitle(title: "Layers").fixedSize()
                PSIconButton(icon: "square.3.layers.3d", title: "Copper", selected: state.showCopper) { state.showCopper.toggle() }
                PSIconButton(icon: "cpu", title: "Components", selected: state.showComponents) { state.showComponents.toggle() }
                PSIconButton(icon: "textformat", title: "Legend / silkscreen", selected: state.showSilk) { state.showSilk.toggle() }
                PSVDivider()
                PSSectionTitle(title: "Mechanical").fixedSize()
                PSLabelButton(title: "Enclosure", icon: "cube.transparent", selected: state.enclosureURL != nil) { state.chooseEnclosure() }
                PSIconButton(icon: "xmark.circle", title: "Remove enclosure", enabled: state.enclosureURL != nil) { state.clearEnclosure() }
                PSVDivider()
                PSSectionTitle(title: "Export").fixedSize()
                PSLabelButton(title: "Fabrication", icon: "square.and.arrow.up", enabled: !state.exporting) {
                    state.requestFabrication(model: model)
                }
                PSLabelButton(title: "BOM", icon: "list.bullet.rectangle", enabled: !state.exporting) {
                    state.exportFiles(fabrication: false, model: model)
                }
                PSToolMenu(icon: "cube", title: "3D Model") {
                    Button("USDZ…") { state.exportModel("usdz", model: model) }
                    Button("OBJ…") { state.exportModel("obj", model: model) }
                }
        }
    }
    private var selectedID: UUID? {
        model.ecad.probe?.componentIDs.count == 1 ? model.ecad.probe?.componentIDs.first : nil
    }
}

struct PSVDivider: View {
    var body: some View { Rectangle().fill(Color(nsColor: PSColor.hairline)).frame(width: 1, height: 20).padding(.horizontal, 3) }
}

struct Board3DStatusBar: View {
    @ObservedObject var model: Workspace
    var body: some View {
        HStack(spacing: 8) {
            Text(model.board3D.status).lineLimit(1).truncationMode(.tail)
            Spacer()
            if model.board3D.exporting { ProgressView().controlSize(.mini) }
            Text("\(model.ecad.document.placements.count) placed · \(model.ecad.components.count) components")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 10.5))
        .padding(.horizontal, 10).frame(height: 23)
        .background(Color(nsColor: PSColor.toolbar))
    }
}

struct Board3DWorkspaceView: View {
    @ObservedObject var model: Workspace
    var body: some View {
        @Bindable var state = model.board3D
        VStack(spacing: 0) {
            ZStack {
                Color(nsColor: PSColor.boardCanvas)
                if let graph = state.graph {
                    BoardSceneCanvas(graph: graph, store: model.ecad, collisions: state.collisions, probe: model.ecad.probe,
                                     focusRequest: state.focusRequest, resetRequest: state.resetRequest, orientation: state.orientation,
                                     orthographic: state.orthographic, copper: state.showCopper,
                                     components: state.showComponents, silk: state.showSilk,
                                     cameraMode: state.cameraMode, zoomRequest: state.zoomRequest,
                                     sectionView: state.sectionView, sectionHeight: state.sectionHeight)
                } else {
                    ProgressView("Preparing board").controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PSHairline()
            Board3DStatusBar(model: model)
        }
        .onAppear { state.rebuild(store: model.ecad, folder: model.folder) }
        .onChange(of: model.ecad.document) { _, _ in state.rebuild(store: model.ecad, folder: model.folder) }
        .onChange(of: model.ecad.probe) { _, probe in
            if probe?.source != .board3D { state.focusRequest += 1 }
        }
        .sheet(item: $state.editing) { component in
            ECADPartInspector(component: component) { updated in
                try model.ecad.update { d in
                    guard let i = d.components.firstIndex(where: { $0.id == updated.id }) else { return }
                    d.components[i].value = updated.value; d.components[i].mpn = updated.mpn
                    d.components[i].supplyInfo = updated.supplyInfo; d.components[i].model3D = updated.model3D
                    d.components[i].bodyHeightMM = updated.bodyHeightMM
                }
            }
        }
        .alert("Review manufacturing output", isPresented: $state.exportAlert) {
            Button("Cancel", role: .cancel) { state.pendingFabrication = false }
            Button("Export review files") {
                if state.pendingFabrication { state.exportFiles(fabrication: true, model: model) }
                state.pendingFabrication = false
            }
        } message: {
            Text(ECADManufacturingExport.warningMessage(model.ecad.snapshot))
        }
    }
}

// MARK: - Inspector

struct Board3DInspector: View {
    @ObservedObject var model: Workspace
    private var rows: [ECADBOMRow] { ECADManufacturing.bom(model.ecad.document) }
    private var selected: UUID? { model.ecad.probe?.componentIDs.count == 1 ? model.ecad.probe?.componentIDs.first : nil }
    var body: some View {
        @Bindable var state = model.board3D
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                PSSectionTitle(title: "Board", trailing: "\(model.ecad.document.placements.count) placed")
                Text("\(model.ecad.document.board.copperLayers.count)-layer · \(model.ecad.components.count) components · \(model.ecad.document.traces.count) traces")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                PSSegmented(options: [(0, "BOM"), (1, "Mechanical")], selection: Binding(
                    get: { state.inspectorTab == "Mechanical" ? 1 : 0 },
                    set: { state.inspectorTab = $0 == 1 ? "Mechanical" : "BOM" }))
            }
            .padding(.horizontal, 10).padding(.top, 9).padding(.bottom, 8)
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if state.inspectorTab == "BOM" {
                        PSSectionTitle(title: "Bill of materials", trailing: "\(rows.count)")
                        Text("Supplier prices and stock are saved snapshots.")
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        if rows.isEmpty {
                            PSEmptyState(icon: "list.bullet.rectangle", title: "No components",
                                         message: "Place components in the schematic to build a BOM.")
                        }
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                            Button {
                                if let ref = row.designators.first,
                                   let c = model.ecad.components.first(where: { $0.designator == ref }) {
                                    model.ecad.select(.component(c.id), from: .board3D)
                                    state.focusRequest += 1
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(row.designators.joined(separator: ", "))
                                            .font(.system(size: 11.5, weight: .semibold))
                                        Spacer()
                                        PSBadge(text: "×\(row.quantity)")
                                    }
                                    Text(row.value).font(.system(size: 11))
                                    Text(row.mpn ?? "No MPN").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    HStack(spacing: 5) {
                                        if let price = row.extendedPrice {
                                            Text("\(NSDecimalNumber(decimal: price).stringValue) \(row.currency ?? "")")
                                                .font(.system(size: 10, design: .monospaced))
                                        }
                                        Text("\(row.lifecycle.rawValue) · stock \(row.stock.map(String.init) ?? "unknown")")
                                            .font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                }
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        PSInspectorSection(title: "Enclosure alignment") {
                            Text("USDZ or OBJ in millimeters, Y up. The board is centered at the world origin.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            vectorFields("Position mm", value: $state.enclosurePosition)
                            vectorFields("Rotation °", value: $state.enclosureRotation)
                            Button("Apply alignment") { state.alignEnclosure() }
                                .disabled(state.enclosureURL == nil).controlSize(.small)
                            Text("\(state.collisions.count) possible collisions")
                                .font(.system(size: 11))
                                .foregroundStyle(state.collisions.isEmpty ? Color.secondary : Color.red)
                            Text("Collision checks use mesh bounding boxes. Inspect flagged parts in the source CAD tool.")
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(model.ecad.components.filter { state.collisions.contains($0.id) }) { c in
                                Text(c.designator).font(.system(size: 11)).foregroundStyle(.red)
                            }
                            if let graph = state.graph {
                                ForEach(Array(graph.notices.enumerated()), id: \.offset) { _, notice in
                                    Text(notice).font(.system(size: 10)).foregroundStyle(.orange)
                                }
                            }
                        }
                    }
                    PSHairline()
                    PSInspectorSection(title: "Selection") {
                        if let id = selected, let c = model.ecad.components.first(where: { $0.id == id }) {
                            Text("\(c.designator) · \(c.value)").font(.system(size: 12, weight: .semibold))
                            Text(c.footprint.needsReview ? "Footprint needs review" : "Footprint verified")
                                .font(.system(size: 10.5))
                                .foregroundStyle(c.footprint.needsReview ? Color.orange : Color.secondary)
                            if let placement = model.ecad.document.placements[id] {
                                Text(String(format: "X %.2f · Y %.2f · %.0f°%@", placement.position.x, placement.position.y,
                                            placement.rotation, placement.bottom ? " · bottom" : ""))
                                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                            } else {
                                Text("Unplaced").font(.system(size: 10.5)).foregroundStyle(.orange)
                            }
                            Button("Edit \(c.designator) properties…") { state.editing = c }.controlSize(.small)
                            Button("Show in Schematic") {
                                model.schematic.navigate(c.sheetID)
                                model.schematic.selectOnly(.component(c.id))
                                model.ecad.select(.component(c.id), from: .schematic)
                                model.revealEditor(.schematic)
                            }.controlSize(.small)
                        } else {
                            Text("Click a component in the 3D view or pick one below to inspect it.")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Menu("Edit component…") {
                            ForEach(model.ecad.components.sorted(by: { $0.designator < $1.designator })) { c in
                                Button(c.designator + " · " + c.value) { state.editing = c }
                            }
                        }.controlSize(.small).fixedSize()
                    }
                }
                .padding(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .psInspectorBackground()
    }

    private func vectorFields(_ title: String, value: Binding<ECADVector3>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField("X", value: value.x, format: .number).psField()
                TextField("Y", value: value.y, format: .number).psField()
                TextField("Z", value: value.z, format: .number).psField()
            }
        }
    }
}
