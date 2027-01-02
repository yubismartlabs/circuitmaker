import SwiftUI
import AppKit

struct PCBWorkspace: View {
    @ObservedObject var model: Workspace
    @State private var tool = "Select"
    @State private var layer = CopperLayer.top
    @State private var selected: String?
    @State private var routeTerminal: String?
    @State private var routePoints: [PCBPoint] = []
    @State private var pointer: PCBPoint?
    @State private var dragging: String?
    @State private var dragOffset = PCBPoint(0,0)
    @State private var zoom = 1.0
    @State private var showRats = true
    @State private var showFab = true
    @State private var showCourtyard = false
    @State private var showPinNames = true
    @State private var hoverPad: String?
    @State private var cornerStyle = "45°"
    @State private var issues: [String] = []
    @State private var checked = false
    @State private var editing: PCBFootprint?
    @State private var preview3D = false
    @FocusState private var focused: Bool

    private var board: PCBLayout { model.circuit.pcb ?? PCBLayout() }
    private var nets: SchematicNets { SchematicNets(model.circuit) }
    private func change(_ action: (inout PCBLayout) -> Void) {
        model.change { doc in
            var pcb = doc.pcb ?? PCBLayout()
            action(&pcb)
            doc.pcb = pcb
        }
        checked = false
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Tool", selection: $tool) {
                    ForEach(["Select", "Route"], id: \.self) { Text($0).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 135)
                    .onChange(of: tool) { _, _ in cancelRoute() }
                Picker("Copper", selection: Binding(get: { layer }, set: { layer = $0; cancelRoute() })) {
                    ForEach(CopperLayer.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 110)
                Button("Via") { placeVia() }.disabled(routeTerminal == nil)
                if tool == "Route" {
                    Picker("Corners", selection: $cornerStyle) {
                        Text("45°").tag("45°")
                        Text("90°").tag("90°")
                    }.frame(width: 90)
                }
                Toggle("Connections", isOn: $showRats).toggleStyle(.checkbox)
                Menu("Footprint Layers") {
                    Toggle("Fabrication outlines", isOn: $showFab)
                    Toggle("Courtyards", isOn: $showCourtyard)
                    Toggle("Pin names", isOn: $showPinNames)
                }.fixedSize()
                Spacer()
                Button { zoom = max(0.5, zoom-0.25) } label: { Image(systemName: "minus.magnifyingglass") }
                Text("\(Int(zoom*100))%").font(.caption.monospacedDigit())
                Button { zoom = min(3, zoom+0.25) } label: { Image(systemName: "plus.magnifyingglass") }
                Button("Check") { issues = PCBGeometry.check(board, circuit: model.circuit); checked = true }
                Button("3D Preview") { preview3D = true }
                Button("Export…") { exportBoard() }
            }.padding(10).background(.bar)
            Divider()
            HSplitView {
                boardView.frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                inspector.frame(minWidth: 190, idealWidth: 235, maxWidth: 290)
            }
            if checked {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Design rule check").font(.headline)
                        if issues.isEmpty { Text("No issues found by the current checks.").foregroundStyle(.green) }
                        ForEach(Array(issues.enumerated()), id: \.offset) { _, issue in
                            Text(issue).font(.caption).foregroundStyle(.orange)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                }.frame(height: 110)
            }
            HStack {
                Text(hoverPad ?? (routeTerminal == nil ? (tool == "Route" ? "Click a pad to start routing." : "Drag footprints to place them.") :
                        "Click a matching pad to finish, click empty space for a corner, or add a via."))
                Spacer()
                if routeTerminal != nil { Button("Cancel") { cancelRoute() } }
            }.font(.caption).foregroundStyle(.secondary).padding(7).background(.bar)
        }
        .onAppear { model.preparePCB() }
        .onChange(of: model.circuit.parts.map(\.id)) { _, _ in model.preparePCB() }
        .focusable().focused($focused).focusEffectDisabled()
        .onDeleteCommand { if focused { deleteSelected() } }
        .onExitCommand { cancelRoute() }
        .sheet(isPresented: $preview3D) { PCBPreview(board: board) }
        .sheet(item: $editing) { footprint in
            FootprintEditor(footprint: footprint) { updated in
                change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == updated.id }) { doc.footprints[i] = updated } }
            }
        }
    }
    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("BOARD").font(.caption.bold()).foregroundStyle(.secondary)
            HStack {
                Text("Width")
                TextField("mm", value: setting(\.width, range: 10...500), format: .number).frame(width: 55)
                Text("mm")
            }
            HStack {
                Text("Height")
                TextField("mm", value: setting(\.height, range: 10...500), format: .number).frame(width: 55)
                Text("mm")
            }
            HStack {
                Text("Trace")
                TextField("mm", value: setting(\.traceWidth, range: 0.1...5), format: .number).frame(width: 55)
                Text("mm")
            }
            HStack {
                Text("Clearance")
                TextField("mm", value: setting(\.clearance, range: 0.1...5), format: .number).frame(width: 55)
                Text("mm")
            }
            Divider()
            if let f = board.footprints.first(where: { $0.id == selected }) {
                Text(f.name).font(.headline)
                if f.needsReview { Text("Generic footprint. Verify dimensions before fabrication.").font(.caption).foregroundStyle(.orange) }
                HStack {
                    Button("Rotate") {
                        change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == f.id }) {
                            doc.footprints[i].rotation = (doc.footprints[i].rotation+90).truncatingRemainder(dividingBy: 360)
                        } }
                    }
                    Button("Edit Pads…") { editing = f }
                }
                if model.circuit.parts.contains(where: { $0.id == f.id && $0.kind == .uno }), f.isModule != true {
                    Button("Use Uno R3 Module…") {
                        let alert = NSAlert()
                        alert.messageText = "Replace the Uno footprint?"
                        alert.informativeText = "Header positions will change. Check and reroute existing tracks afterward."
                        alert.addButton(withTitle: "Replace"); alert.addButton(withTitle: "Cancel")
                        guard alert.runModal() == .alertFirstButtonReturn, var module = UnoModule.footprint() else { return }
                        module.id = f.id; module.x = f.x; module.y = f.y; module.rotation = f.rotation
                        module.placed = f.placed; module.reference = f.reference
                        change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == f.id }) { doc.footprints[i] = module } }
                    }
                }
                Button("Unplace") {
                    change { doc in
                        if let i = doc.footprints.firstIndex(where: { $0.id == f.id }) { doc.footprints[i].placed = false }
                    }; selected = nil
                }
            } else if board.traces.contains(where: { $0.id == selected }) || board.vias.contains(where: { $0.id == selected }) {
                Button("Delete copper", role: .destructive) { deleteSelected() }
            }
            Text("UNPLACED").font(.caption.bold()).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(board.footprints.filter { !$0.placed }) { f in
                        Button {
                            change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == f.id }) {
                                doc.footprints[i].placed = true
                                doc.footprints[i].x = doc.width/2; doc.footprints[i].y = doc.height/2
                            } }
                            selected = f.id; tool = "Select"
                        } label: { Label(f.name, systemImage: "plus.square") }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Select a component to edit its pads. Circuit changes update the net connections when you return to PCB view.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(12).background(Color(nsColor: .controlBackgroundColor))
    }
    private func setting(_ key: WritableKeyPath<PCBLayout, Double>, range: ClosedRange<Double>) -> Binding<Double> {
        Binding(get: { board[keyPath: key] }, set: { value in
            guard value.isFinite else { return }
            change { $0[keyPath: key] = min(range.upperBound, max(range.lowerBound, value)) }
        })
    }
    private var boardView: some View {
        GeometryReader { geometry in
            let scale = max(0.5, min((geometry.size.width-48)/board.width, (geometry.size.height-48)/board.height)) * zoom
            let width = board.width*scale+48, height = board.height*scale+48
            ScrollView([.horizontal, .vertical]) {
                Canvas { ctx, _ in
                    var local = ctx
                    local.translateBy(x: 24, y: 24)
                    local.scaleBy(x: scale, y: scale)
                    var draft = board
                    if let dragging, let i = draft.footprints.firstIndex(where: { $0.id == dragging }) {
                        draft.footprints[i].x += dragOffset.x; draft.footprints[i].y += dragOffset.y
                    }
                    draw(&local, board: draft, scale: scale)
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let start = world(value.startLocation, scale: scale)
                        let now = world(value.location, scale: scale)
                        if tool == "Select" && dragging == nil,
                           let f = hitFootprint(start) { dragging = f.id; selected = f.id }
                        if dragging != nil {
                            dragOffset = PCBPoint(now.x-start.x, now.y-start.y)
                        }
                        if tool == "Route" { pointer = now }
                    }
                    .onEnded { value in
                        let point = world(value.location, scale: scale)
                        if let id = dragging {
                            if hypot(value.translation.width, value.translation.height) > 3 {
                                change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == id }) {
                                    doc.footprints[i].x += dragOffset.x; doc.footprints[i].y += dragOffset.y
                                } }
                            }
                            dragging = nil; dragOffset = PCBPoint(0,0)
                        } else if hypot(value.translation.width, value.translation.height) < 5 { tap(point) }
                    })
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p):
                        let point = world(p, scale: scale)
                        if tool == "Route" { pointer = point }
                        if let (terminal, center, _) = hitPad(point, includeUnconnected: true) {
                            let fields = terminal.split(separator: ":").map(String.init)
                            if fields.count == 2, let part = model.circuit.parts.first(where: { $0.id == fields[0] }) {
                                let physical = board.footprints.first(where: { $0.id == fields[0] }).flatMap { f in
                                    f.pads.first(where: { PCBGeometry.distance(f.world($0.position),center) < 0.001 })?.label
                                }
                                let name = physical ?? part.definition?.pins.first(where: { $0.number == fields[1] })?.name ?? fields[1]
                                hoverPad = "\(part.reference ?? part.title) · Pad \(fields[1]) · \(name) · \(nets.byTerminal[terminal] ?? "Unconnected")"
                            }
                        } else { hoverPad = nil }
                    case .ended:
                        hoverPad = nil
                        if routeTerminal == nil { pointer = nil }
                    }
                }
                .contextMenu {
                    if board.footprints.contains(where: { $0.id == selected }) {
                        Button("Rotate footprint") {
                            change { doc in if let i = doc.footprints.firstIndex(where: { $0.id == selected }) {
                                doc.footprints[i].rotation = (doc.footprints[i].rotation+90).truncatingRemainder(dividingBy: 360)
                            } }
                        }
                    }
                    if selected != nil { Button("Remove selection", role: .destructive) { deleteSelected() } }
                    Button("Cancel routing") { cancelRoute() }.disabled(routeTerminal == nil)
                }
            }
            .overlay {
                // The board canvas below owns pointer coordinates in board millimeters.
                Color.clear.allowsHitTesting(false)
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }
    private func world(_ p: CGPoint, scale: Double) -> PCBPoint {
        PCBPoint(((p.x-24)/scale*4).rounded()/4, ((p.y-24)/scale*4).rounded()/4)
    }
    private func hitPad(_ p: PCBPoint, includeUnconnected: Bool = false) -> (String, PCBPoint, Bool)? {
        for f in board.footprints where f.placed {
            for pad in f.pads {
                if pad.unconnected == true && !includeUnconnected { continue }
                let center = f.world(pad.position)
                if PCBGeometry.distance(p,center) <= max(1, max(pad.width,pad.height)/2 + 0.6) {
                    return (f.id + ":" + pad.number, center, (pad.drill ?? 0) > 0)
                }
            }
        }
        return nil
    }
    private func hitFootprint(_ p: PCBPoint) -> PCBFootprint? {
        board.footprints.last { f in
            guard f.placed else { return false }
            if f.pads.contains(where: { PCBGeometry.distance(p, f.world($0.position)) < max(2, max($0.width,$0.height)/2) }) ||
                PCBGeometry.distance(p,PCBPoint(f.x,f.y)) < 2 { return true }
            for graphic in PCBArtwork.graphics(f) {
                for points in PCBArtwork.paths(graphic, footprint: f) {
                    if zip(points,points.dropFirst()).contains(where: { PCBGeometry.pointSegment(p,$0.0,$0.1) < 0.7 }) { return true }
                }
            }
            return false
        }
    }
    private func hitCopper(_ p: PCBPoint) -> (String, PCBPoint)? {
        for via in board.vias where PCBGeometry.distance(p, via.point) < 0.8 { return (via.terminal, via.point) }
        for trace in board.traces where trace.layer == layer {
            for (a,b) in zip(trace.points, trace.points.dropFirst()) {
                guard PCBGeometry.pointSegment(p,a,b) < max(0.5, trace.width/2) else { continue }
                let dx = b.x-a.x, dy = b.y-a.y, d = dx*dx+dy*dy
                let t = d == 0 ? 0 : max(0, min(1, ((p.x-a.x)*dx+(p.y-a.y)*dy)/d))
                return (trace.terminal, PCBPoint(a.x+t*dx, a.y+t*dy))
            }
        }
        return nil
    }
    private func tap(_ p: PCBPoint) {
        if tool == "Route" {
            let pad = hitPad(p)
            if let terminal = routeTerminal {
                if let (target, point, through) = pad, target != terminal {
                    guard nets.byTerminal[target] == nets.byTerminal[terminal] else {
                        model.error = "These pads belong to different schematic nets."; return
                    }
                    guard layer == .top || through else {
                        model.error = "Add a via to reach this top-layer pad."; return
                    }
                    var points = routePoints; append(point, to: &points)
                    let current = layer, width = board.traceWidth
                    if points.count > 1 { change { $0.traces.append(PCBTrace(terminal: terminal, layer: current, width: width, points: points)) } }
                    cancelRoute()
                } else if pad == nil {
                    if let (target, point) = hitCopper(p), nets.byTerminal[target] == nets.byTerminal[terminal] {
                        var points = routePoints; append(point, to: &points)
                        let current = layer, width = board.traceWidth
                        if points.count > 1 { change { $0.traces.append(PCBTrace(terminal: terminal, layer: current, width: width, points: points)) } }
                        cancelRoute()
                    } else { append(p, to: &routePoints) }
                }
            } else if let (terminal, point, through) = pad {
                guard layer == .top || through else { model.error = "This pad is on the top layer."; return }
                routeTerminal = terminal; routePoints = [point]
            } else if let (terminal, point) = hitCopper(p) {
                routeTerminal = terminal; routePoints = [point]
            }
            return
        }
        if let f = hitFootprint(p) { selected = f.id; focused = true; return }
        if let via = board.vias.first(where: { PCBGeometry.distance($0.point,p) < 1 }) { selected = via.id; return }
        selected = board.traces.first { trace in
            zip(trace.points, trace.points.dropFirst()).contains { PCBGeometry.pointSegment(p,$0.0,$0.1) < max(0.7, trace.width/2) }
        }?.id
    }
    private func draw(_ ctx: inout GraphicsContext, board: PCBLayout, scale: Double) {
        let outline = CGRect(x: 0, y: 0, width: board.width, height: board.height)
        ctx.fill(Path(outline), with: .color(Color(red: 0.07, green: 0.23, blue: 0.20)))
        ctx.stroke(Path(outline), with: .color(.green), lineWidth: 1/scale)
        func path(_ points: [PCBPoint]) -> Path {
            var p = Path()
            if let first = points.first { p.move(to: first.cg); for point in points.dropFirst() { p.addLine(to: point.cg) } }
            return p
        }
        let netMap = nets
        if showRats {
            var groups: [String: [PCBPoint]] = [:]
            for f in board.footprints where f.placed {
                for pad in f.pads where pad.unconnected != true {
                    if let net = netMap.byTerminal[f.id + ":" + pad.number] {
                        groups[net, default: []].append(f.world(pad.position))
                    }
                }
            }
            for points in groups.values where points.count > 1 {
                for (a,b) in zip(points,points.dropFirst()) {
                    ctx.stroke(path([a,b]), with: .color(.yellow.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 0.7/scale, dash: [2/scale,3/scale]))
                }
            }
        }
        for trace in board.traces {
            let color: Color = trace.id == selected ? .white : trace.layer == .top ? .red : .blue
            ctx.stroke(path(trace.points), with: .color(color), style: StrokeStyle(lineWidth: trace.width, lineCap: .round, lineJoin: .round))
        }
        for f in board.footprints where f.placed {
            if showFab {
                for body in PCBArtwork.bodies(f) {
                    ctx.fill(path(body), with: .color(f.isModule == true ? Color.cyan.opacity(0.20) : Color.gray.opacity(0.22)))
                }
            }
            for graphic in PCBArtwork.graphics(f) {
                let visible = graphic.layer == "F.SilkS" || (showFab && graphic.layer == "F.Fab") ||
                    (showCourtyard && graphic.layer == "F.CrtYd")
                guard visible else { continue }
                let color: Color = f.id == selected ? .cyan :
                    graphic.layer == "F.SilkS" ? .white :
                    graphic.layer == "F.CrtYd" ? .purple : .white.opacity(0.65)
                if let point = graphic.points.first, ["reference","value","text"].contains(graphic.type) {
                    let text = graphic.type == "reference" ? (f.reference ?? "REF") :
                        graphic.type == "value" ? f.name : (graphic.text ?? "")
                    ctx.draw(Text(text).font(.system(size: 1.1)).foregroundStyle(color), at: f.world(PCBPoint(point.x,point.y)).cg)
                } else {
                    for points in PCBArtwork.paths(graphic, footprint: f) {
                        ctx.stroke(path(points), with: .color(color),
                                   style: StrokeStyle(lineWidth: max(graphic.width, 0.06), lineCap: .round, lineJoin: .round))
                    }
                }
            }
            let part = model.circuit.parts.first(where: { $0.id == f.id })
            for pad in f.pads {
                let c = f.world(pad.position)
                let shape = pad.shape == "circle" && abs(pad.width-pad.height) < 0.001
                    ? Path(ellipseIn: CGRect(x: c.x-pad.width/2, y: c.y-pad.height/2, width: pad.width, height: pad.height))
                    : path(PCBGeometry.padPolygon(pad, footprint: f) + [PCBGeometry.padPolygon(pad, footprint: f)[0]])
                ctx.fill(shape, with: .color(.orange))
                if let drill = pad.drill, drill > 0 {
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x-drill/2, y: c.y-drill/2, width: drill, height: drill)), with: .color(.black))
                }
                if showPinNames && f.isModule == true {
                    let offset = PCBPoint(pad.position.x, pad.position.y + (pad.position.y < 0 ? 1.9 : -1.9))
                    var label = ctx
                    let loc = f.world(offset)
                    label.translateBy(x: loc.x, y: loc.y)
                    label.rotate(by: .degrees(f.rotation - 90))
                    label.draw(Text(pad.label ?? pad.number).font(.system(size: 0.85, weight: .medium)).foregroundStyle(.white), at: .zero)
                } else if showPinNames && (f.id == selected || scale > 8) {
                    let name = part?.definition?.pins.first(where: { $0.number == pad.number })?.name ?? pad.label ?? pad.number
                    ctx.draw(Text(name).font(.system(size: 0.85, weight: .semibold)).foregroundStyle(.white),
                             at: CGPoint(x: c.x, y: c.y - max(pad.width,pad.height)/2 - 0.55))
                }
            }
            for hole in f.holes ?? [] {
                let c = f.world(hole.position), r = hole.diameter/2
                let circle = Path(ellipseIn: CGRect(x: c.x-r, y: c.y-r, width: 2*r, height: 2*r))
                ctx.fill(circle, with: .color(.black))
                ctx.stroke(circle, with: .color(.white), lineWidth: 0.12)
            }
            if !PCBArtwork.graphics(f).contains(where: { $0.type == "reference" && $0.layer == "F.SilkS" }) {
                let y = (f.pads.map { f.world($0.position).y - max($0.width,$0.height)/2 }.min() ?? f.y) - 1.3
                ctx.draw(Text(f.reference ?? f.name).font(.system(size: 1.3)).foregroundStyle(f.id == selected ? .yellow : .white),
                         at: CGPoint(x: f.x, y: y))
            }
        }
        for via in board.vias {
            let p = via.point
            ctx.fill(Path(ellipseIn: CGRect(x: p.x-via.diameter/2, y: p.y-via.diameter/2, width: via.diameter, height: via.diameter)), with: .color(.orange))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x-via.drill/2, y: p.y-via.drill/2, width: via.drill, height: via.drill)), with: .color(.black))
        }
        if routeTerminal != nil {
            var preview = routePoints
            if let pointer { append(pointer, to: &preview) }
            ctx.stroke(path(preview), with: .color(.cyan), style: StrokeStyle(lineWidth: board.traceWidth, lineCap: .round, lineJoin: .round))
        }
    }
    private func cancelRoute() { routeTerminal = nil; routePoints = []; pointer = nil }
    private func placeVia() {
        guard let terminal = routeTerminal, let point = pointer ?? routePoints.last else { return }
        var points = routePoints
        append(point, to: &points)
        guard let end = points.last else { return }
        let currentLayer = layer, width = board.traceWidth
        change { doc in
            if points.count > 1 { doc.traces.append(PCBTrace(terminal: terminal, layer: currentLayer, width: width, points: points)) }
            doc.vias.append(PCBVia(terminal: terminal, point: end))
        }
        layer = layer == .top ? .bottom : .top
        routeTerminal = terminal; routePoints = [end]; pointer = end
    }
    private func append(_ point: PCBPoint, to points: inout [PCBPoint]) {
        guard let last = points.last else { points.append(point); return }
        if abs(last.x-point.x) > 0.001 && abs(last.y-point.y) > 0.001 {
            let dx = point.x-last.x, dy = point.y-last.y
            if cornerStyle == "45°" {
                let diagonal = min(abs(dx),abs(dy))
                if abs(dx) > abs(dy) {
                    let bend = PCBPoint(point.x - (dx > 0 ? diagonal : -diagonal), last.y)
                    if PCBGeometry.distance(last,bend) > 0.001 { points.append(bend) }
                } else {
                    let bend = PCBPoint(last.x, point.y - (dy > 0 ? diagonal : -diagonal))
                    if PCBGeometry.distance(last,bend) > 0.001 { points.append(bend) }
                }
            } else { points.append(PCBPoint(point.x,last.y)) }
        }
        if PCBGeometry.distance(points.last!, point) > 0.001 { points.append(point) }
    }
    private func deleteSelected() {
        guard let id = selected else { return }
        change { doc in
            doc.traces.removeAll { $0.id == id }; doc.vias.removeAll { $0.id == id }
            if let i = doc.footprints.firstIndex(where: { $0.id == id }) { doc.footprints[i].placed = false }
        }
        selected = nil
    }
    private func exportBoard() {
        let problems = PCBGeometry.check(board, circuit: model.circuit)
        if !problems.isEmpty {
            issues = problems; checked = true
            let alert = NSAlert()
            alert.messageText = "Board has design rule warnings"
            alert.informativeText = "Review the warnings before fabrication. Export the current board anyway?"
            alert.addButton(withTitle: "Review"); alert.addButton(withTitle: "Export Anyway")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.message = "Choose a folder for the fabrication output."
        guard panel.runModal() == .OK, let base = panel.url else { return }
        let destination = base.appendingPathComponent(model.name + "-PCB-" + String(UUID().uuidString.prefix(8)), isDirectory: true)
        do {
            try PCBManufacturing.export(board, to: destination)
            try PCBManufacturing.exportAssembly(board, circuit: model.circuit, to: destination)
            model.output += "PCB fabrication files exported to \(destination.path).\n"
        } catch { model.error = error.localizedDescription }
    }
}

struct FootprintEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var footprint: PCBFootprint
    var onSave: (PCBFootprint) -> Void
    @State private var verified = false
    @State private var error = ""
    @State private var editingGraphics = false
    @State private var showHoles = false

    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(
                icon: "square.dashed",
                title: "Edit Footprint Pads",
                subtitle: "Coordinates and dimensions are in millimeters. Pad numbers must match schematic pins."
            ) {
                PSDialogButton(title: "Load KiCad Footprint…", icon: "square.and.arrow.down") {
                    loadKiCad()
                }
            }
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PSDialogCard(title: "Definition", icon: "tag") {
                        PSDialogFieldRow(label: "Footprint name", labelWidth: 110) {
                            TextField("Footprint name", text: $footprint.name).psDialogField()
                        }
                    }
                    PSDialogCard(title: "Pads", icon: "rectangle.grid.2x2") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                padHeader("Pin", width: 62)
                                padHeader("X", width: 80)
                                padHeader("Y", width: 80)
                                padHeader("Width", width: 80)
                                padHeader("Height", width: 80)
                                padHeader("Drill", width: 80)
                                padHeader("Angle", width: 80)
                                padHeader("Shape", width: 116)
                                Spacer(minLength: 26)
                            }
                            PSHairline()
                            if footprint.pads.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.dashed").font(.system(size: 12)).foregroundStyle(.tertiary)
                                    Text("No pads yet. Add a pad or load a KiCad footprint.")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .frame(height: 44)
                            } else {
                                ScrollView {
                                    VStack(spacing: 5) {
                                        ForEach(footprint.pads.indices, id: \.self) { i in
                                            padRow(i)
                                        }
                                    }
                                    .padding(1)
                                }
                                .frame(height: min(150, CGFloat(footprint.pads.count) * 31 + 2))
                            }
                            HStack(spacing: 8) {
                                PSDialogButton(title: "Add Pad", icon: "plus", compact: true) {
                                    footprint.pads.append(PCBPad(number: String(footprint.pads.count + 1),
                                                                 position: PCBPoint(0, 0),
                                                                 width: 1.8, height: 1.8, drill: 0.9))
                                }
                                Spacer()
                                PSDialogButton(title: "Edit Outlines…", icon: "scribble", compact: true) {
                                    editingGraphics = true
                                }
                                PSDialogButton(title: "Generate Outline", icon: "wand.and.stars", compact: true) {
                                    footprint.graphics = PCBArtwork.generic(kind: .custom, pads: footprint.pads)
                                }
                            }
                        }
                    }
                    if let holes = footprint.holes, !holes.isEmpty {
                        DisclosureGroup(isExpanded: $showHoles) {
                            VStack(spacing: 5) {
                                ForEach(holes.indices, id: \.self) { i in
                                    HStack(spacing: 6) {
                                        Text("\(i + 1)").font(.system(size: 11)).foregroundStyle(.secondary)
                                            .frame(width: 20, alignment: .leading)
                                        TextField("X", value: holeDouble(i, \.position.x), format: .number)
                                            .psDialogField().frame(width: 58)
                                        TextField("Y", value: holeDouble(i, \.position.y), format: .number)
                                            .psDialogField().frame(width: 58)
                                        TextField("Diameter", value: holeDouble(i, \.diameter), format: .number)
                                            .psDialogField().frame(width: 64)
                                        Toggle("Drill carrier board", isOn: holeBool(i, \.drillOnBoard))
                                            .toggleStyle(.checkbox).font(.system(size: 11))
                                    }
                                }
                            }
                            .padding(.top, 8)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "circle.dashed").font(.system(size: 11)).foregroundStyle(.secondary)
                                Text("Mounting holes").font(.system(size: 12, weight: .semibold))
                                Text("\(holes.count)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                        .padding(12)
                        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
                    }
                    Toggle("I have verified these dimensions against the part datasheet", isOn: $verified)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                }
                .padding(16)
            }
            PSDialogFooter(message: error, tone: .error) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Save", style: .primary, shortcut: .defaultAction) { save() }
                }
            }
        }
        .frame(width: 780, height: 560)
        .background(Color(nsColor: PSColor.panel))
        .sheet(isPresented: $editingGraphics) {
            FootprintArtworkEditor(graphics: Binding(
                get: { PCBArtwork.graphics(footprint) },
                set: { footprint.graphics = $0 }), pads: footprint.pads)
        }
    }

    private func padHeader(_ title: String, width: CGFloat) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9, weight: .semibold)).tracking(0.3)
            .foregroundStyle(.secondary)
            .frame(width: width, alignment: .leading)
    }

    private func padRow(_ i: Int) -> some View {
        HStack(spacing: 5) {
            TextField("Pin", text: $footprint.pads[i].number)
                .psDialogField().frame(width: 62)
            padNumberField($footprint.pads[i].position.x, width: 80)
            padNumberField($footprint.pads[i].position.y, width: 80)
            padNumberField($footprint.pads[i].width, width: 80)
            padNumberField($footprint.pads[i].height, width: 80)
            TextField("mm", value: Binding(
                get: { footprint.pads[i].drill ?? 0 },
                set: { footprint.pads[i].drill = $0 > 0 ? $0 : nil }), format: .number)
                .psDialogField().frame(width: 80)
            padNumberField($footprint.pads[i].angle, width: 80)
            PSMenuField(title: footprint.pads[i].shape, width: 116) {
                ForEach(["rect", "circle", "oval", "roundrect"], id: \.self) { shape in
                    Button(shape) { footprint.pads[i].shape = shape }
                }
            }
            PSIconButton(icon: "trash", title: "Remove pad") {
                footprint.pads.remove(at: i)
            }
        }
    }

    private func padNumberField(_ value: Binding<Double>, width: CGFloat) -> some View {
        TextField("mm", value: value, format: .number)
            .psDialogField().frame(width: width)
    }

    private func holeDouble(_ i: Int, _ keyPath: WritableKeyPath<PCBMechanicalHole, Double>) -> Binding<Double> {
        Binding(get: {
            guard let holes = footprint.holes, holes.indices.contains(i) else { return 0 }
            return holes[i][keyPath: keyPath]
        }, set: { value in
            guard var holes = footprint.holes, holes.indices.contains(i) else { return }
            holes[i][keyPath: keyPath] = value
            footprint.holes = holes
        })
    }

    private func holeBool(_ i: Int, _ keyPath: WritableKeyPath<PCBMechanicalHole, Bool>) -> Binding<Bool> {
        Binding(get: {
            guard let holes = footprint.holes, holes.indices.contains(i) else { return true }
            return holes[i][keyPath: keyPath]
        }, set: { value in
            guard var holes = footprint.holes, holes.indices.contains(i) else { return }
            holes[i][keyPath: keyPath] = value
            footprint.holes = holes
        })
    }

    private func loadKiCad() {
        let panel = NSOpenPanel()
        panel.message = "Choose a .kicad_mod footprint."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard let definition = try KiCadImporter.importFile(url).first, !definition.pads.isEmpty else {
                throw ComponentError.invalid("No footprint pads were found.")
            }
            var part = Part(.custom, x: 0, y: 0); part.definition = definition
            let imported = PCBLayout.footprint(part)
            footprint.pads = imported.pads
            footprint.graphics = imported.graphics
            footprint.holes = imported.holes
            footprint.isModule = nil; footprint.internalConnections = nil
            footprint.name = definition.name
            verified = false; error = ""
        } catch { self.error = error.localizedDescription }
    }

    private func save() {
        guard !footprint.pads.isEmpty, footprint.pads.allSatisfy({
            !$0.number.isEmpty && $0.width > 0 && $0.height > 0 &&
            ($0.drill ?? 0) >= 0 && ($0.drill ?? 0) < min($0.width, $0.height) &&
            [$0.position.x, $0.position.y, $0.width, $0.height, $0.angle].allSatisfy(\.isFinite)
        }) else { error = "Enter valid pad dimensions and drill sizes."; return }
        footprint.needsReview = !verified
        onSave(footprint)
        dismiss()
    }
}
