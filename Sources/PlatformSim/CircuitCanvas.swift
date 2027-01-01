import SwiftUI
import UniformTypeIdentifiers

extension Part {
    var size: CGSize {
        switch kind {
        case .uno: return CGSize(width: 150, height: 210)
        case .breadboard: return CGSize(width: 340, height: 178)
        case .relay: return CGSize(width: 100, height: 94)
        case .rgb, .pot: return CGSize(width: 76, height: 70)
        case .custom: return CGSize(width: 180, height: max(100, min(400, CGFloat(pins.count) * 9 + 50)))
        default: return CGSize(width: 64, height: 52)
        }
    }
    func localPin(_ pin: String) -> CGPoint? {
        if kind == .custom, let pin = definition?.pins.first(where: { $0.number == pin }) {
            return customPoint(schematic ? pin.symbol : pin.breadboard)
        }
        let pins = self.pins
        guard let i = pins.firstIndex(of: pin) else { return nil }
        let leftCount = (pins.count + 1) / 2
        if pins.count == 1 { return CGPoint(x: size.width / 2, y: 0) }
        let left = i < leftCount
        let count = left ? leftCount : pins.count - leftCount
        let row = left ? i : i - leftCount
        return CGPoint(x: left ? 0 : size.width, y: size.height * CGFloat(row + 1) / CGFloat(count + 1))
    }
    func customPoint(_ point: GraphicPoint) -> CGPoint {
        guard let definition else { return .zero }
        var points = definition.pins.map { schematic ? $0.symbol : $0.breadboard }
        if schematic {
            points += definition.graphics.flatMap(\.points)
            points += definition.pins.map { pin in
                let a = pin.angle * .pi / 180
                return GraphicPoint(x: pin.symbol.x + cos(a) * pin.length, y: pin.symbol.y - sin(a) * pin.length)
            }
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1, minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        let fit = min((size.width - 48) / max(1, maxX-minX), (size.height - 36) / max(1, maxY-minY))
        let scale = schematic ? fit : min(4.0, fit)
        return CGPoint(x: size.width/2 + (point.x - (minX+maxX)/2)*scale,
                       y: size.height/2 + (point.y - (minY+maxY)/2)*scale)
    }
    func hole(_ label: String, _ row: Int) -> CGPoint {
        let rows: [String: CGFloat] = ["plus": 12, "minus": 23, "A": 42, "B": 53, "C": 64, "D": 75, "E": 86,
                                        "F": 104, "G": 115, "H": 126, "I": 137, "J": 148, "plus2": 158, "minus2": 169]
        return CGPoint(x: 22 + CGFloat(row - 1) * 10.2, y: rows[label] ?? 0)
    }
    func world(_ local: CGPoint) -> CGPoint {
        let dx = local.x - size.width / 2, dy = local.y - size.height / 2
        let angle = rotation * .pi / 180
        return CGPoint(x: x + dx * cos(angle) - dy * sin(angle), y: y + dx * sin(angle) + dy * cos(angle))
    }
}

struct CircuitCanvas: View {
    @ObservedObject var model: Workspace
    @FocusState private var canvasFocused: Bool
    @State private var dragID: String?
    @State private var delta = CGSize.zero
    @State private var panStart: CGSize?
    @State private var dropLocation: CGPoint?
    @State private var magnificationStart: Double?
    @State private var pointer: CGPoint?
    @State private var routePreview: [CGPoint]?
    @State private var routeStart: [CGPoint]?
    @State private var routeWireID: String?
    @State private var routeHandleIndex: Int?
    @State private var routeOffset: CGFloat = 0
    @State private var hoverPin: String?
    private let holes = ["plus","minus","A","B","C","D","E","F","G","H","I","J","plus2","minus2"]
    private func displayed(_ part: Part) -> Part {
        var p = part
        p.schematic = model.schematicView
        if dragID == part.id || (dragID != nil && model.circuit.wires.contains(where: {
            $0.color == "socket" && $0.from.hasPrefix(part.id + ":") && $0.to.hasPrefix((dragID ?? "") + ":hole:")
        })) { p.x += delta.width; p.y += delta.height }
        return p
    }
    private var visibleParts: [Part] { model.circuit.parts.map(displayed) }
    private func route(_ wire: Wire) -> [CGPoint] {
        WireRouting.route(wire, parts: visibleParts, override: routeWireID == wire.id ? routePreview : nil)
    }
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    for x in stride(from: 0.0, through: size.width, by: 20) {
                        for y in stride(from: 0.0, through: size.height, by: 20) {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.secondary.opacity(0.22)))
                        }
                    }
                    let wires = model.circuit.wires.filter { $0.color != "socket" }
                    let ordered = wires.filter { $0.id != model.selection } + wires.filter { $0.id == model.selection }
                    for wire in ordered {
                        let path = WireRouting.path(route(wire))
                        let selected = model.selection == wire.id
                        context.stroke(path, with: .color(Color(nsColor: .textBackgroundColor)),
                                       style: StrokeStyle(lineWidth: selected ? 8 : 6, lineCap: .round, lineJoin: .round))
                        context.stroke(path, with: .color(wireColor(wire.color)),
                                       style: StrokeStyle(lineWidth: selected ? 4 : 2.8, lineCap: .round, lineJoin: .round))
                    }
                    if let pin = model.pendingPin, let pointer,
                       let start = WireRouting.endpoint(pin, parts: visibleParts)?.point {
                        let target = hoverPin.flatMap { WireRouting.endpoint($0, parts: visibleParts)?.point } ?? pointer
                        let preview = WireRouting.orthogonal([start, target])
                        context.stroke(WireRouting.path(preview), with: .color(wireColor(model.wireColor)),
                                       style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [6, 4]))
                    }
                }
                .frame(width: 1400, height: 1000)
                .contentShape(Rectangle())
                .gesture(DragGesture(coordinateSpace: .global).onChanged { value in
                    if model.mode == "Pan" {
                        if panStart == nil { panStart = model.pan }
                        let start = panStart ?? .zero
                        model.pan = CGSize(width: start.width + value.translation.width, height: start.height + value.translation.height)
                    }
                }.onEnded { _ in panStart = nil })
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    if model.mode == "Select" { select(nearestWire(to: value.location)) }
                    if model.mode == "Wire" {
                        if model.reconnect != nil { model.cancelWire() } else { model.pendingPin = nil }
                    }
                })
                .contextMenu {
                    Menu("Add component") {
                        ForEach(PartKind.allCases) { kind in
                            Button(kind.title) {
                                let center = CGPoint(x: (geometry.size.width / 2 - model.pan.width) / model.zoom,
                                                     y: (geometry.size.height / 2 - model.pan.height) / model.zoom)
                                model.add(kind, at: center)
                            }
                        }
                    }
                    Button("Fit circuit to view") { model.fitRequest += 1 }
                    Divider()
                    Button("Undo circuit edit") { model.undo() }.disabled(!model.canUndo)
                    Button("Redo circuit edit") { model.redo() }.disabled(!model.canRedo)
                }
                ForEach(model.circuit.wires.filter { $0.color != "socket" }) { wire in
                    wireTargets(wire)
                }
                ForEach(model.circuit.parts.sorted { ($0.kind == .breadboard ? 0 : 1) < ($1.kind == .breadboard ? 0 : 1) }) { raw in
                    let part = displayed(raw)
                    PartDrawing(part: part, level: model.levels[part.id] ?? 0, levels: model.levels)
                        .overlay(alignment: .top) {
                            if model.schematicView, let ref = model.circuit.designators[part.id] {
                                Text(ref).font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .padding(2).offset(y: -15).allowsHitTesting(false)
                            }
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 9)
                                .stroke(model.selection == part.id ? Color.accentColor : .clear, lineWidth: 2)
                                .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: model.mode == "Interact" ? 0 : 3, coordinateSpace: .global)
                            .onChanged { value in
                                if model.mode == "Select" {
                                    dragID = part.id
                                    delta = CGSize(width: value.translation.width / model.zoom, height: value.translation.height / model.zoom)
                                } else if model.mode == "Interact" && part.kind == .button {
                                    model.interact(part.id, pressed: true)
                                }
                            }.onEnded { value in
                                if model.mode == "Select" {
                                    let target = CGPoint(x: raw.x + value.translation.width / model.zoom,
                                                         y: raw.y + value.translation.height / model.zoom)
                                    model.movePart(raw.id, to: target)
                                    select(raw.id); dragID = nil; delta = .zero
                                } else if model.mode == "Interact" && part.kind == .button {
                                    model.interact(part.id, pressed: false)
                                }
                            })
                        .onTapGesture { if model.mode == "Select" { select(part.id) } }
                        .contextMenu {
                            Button("Inspect component") { model.mode = "Select"; select(part.id) }
                            if !part.pins.isEmpty {
                                Menu("Start wire from") {
                                    ForEach(part.pins, id: \.self) { pin in
                                        Button(pin) { model.mode = "Wire"; model.pin(part.endpoint(pin)) }
                                    }
                                }
                            }
                            Button("Rotate 90°") { model.selection = part.id; model.rotateSelection() }
                            if part.kind != .uno {
                                Button("Duplicate") { model.selection = part.id; model.duplicateSelection() }
                            }
                            Divider()
                            Button("Delete", role: .destructive) { model.selection = part.id; model.deleteSelection() }
                        }
                        .allowsHitTesting(model.mode == "Select" || model.mode == "Interact")
                        .rotationEffect(.degrees(part.rotation))
                        .position(x: part.x, y: part.y)
                    if part.kind == .breadboard {
                        if model.mode == "Wire" {
                            Rectangle().fill(.clear)
                                .frame(width: part.size.width, height: part.size.height)
                                .contentShape(Rectangle())
                                .gesture(SpatialTapGesture().onEnded { value in
                                    if let pin = nearestHole(in: part, at: value.location) { model.pin(pin) }
                                })
                                .rotationEffect(.degrees(part.rotation))
                                .position(x: part.x, y: part.y)
                            if let pending = model.pendingPin,
                               let point = WireRouting.endpoint(pending, parts: [part])?.point {
                                Circle().stroke(.orange, lineWidth: 2)
                                    .frame(width: 10, height: 10).position(point).allowsHitTesting(false)
                            }
                        }
                    } else {
                        ForEach(part.pins, id: \.self) { pin in
                            if let local = part.localPin(pin) {
                                let key = part.endpoint(pin)
                                Circle().fill(model.pendingPin == key ? Color.orange : Color.yellow)
                                    .overlay(Circle().stroke(.black.opacity(0.65), lineWidth: 1))
                                    .frame(width: model.mode == "Wire" ? 12 : 7, height: model.mode == "Wire" ? 12 : 7)
                                    .contentShape(Circle())
                                    .onTapGesture { model.pin(key) }
                                    .contextMenu {
                                        Button("Name connection…") { model.nameNet(key) }
                                        Button("Start wire") { model.mode = "Wire"; model.pin(key) }
                                    }
                                    .onHover { inside in
                                        if inside { hoverPin = key }
                                        else if hoverPin == key { hoverPin = nil }
                                    }
                                    .help(part.definition?.pins.first(where: { $0.number == pin }).map { "\($0.number) · \($0.name)" } ?? pin)
                                    .allowsHitTesting(model.mode == "Select" || model.mode == "Wire")
                                    .position(part.world(local))
                                if let label = model.circuit.netLabels?.first(where: { $0.endpoint == key }),
                                   model.schematicView {
                                    let p = part.world(local)
                                    Text(label.name).font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.green)
                                        .position(x: p.x, y: p.y - 11).allowsHitTesting(false)
                                }
                            }
                        }
                    }
                }
                if let dropLocation {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .frame(width: 70, height: 54)
                        .position(dropLocation).allowsHitTesting(false)
                }
                if model.mode == "Select", let wire = model.circuit.wires.first(where: { $0.id == model.selection && $0.color != "socket" }) {
                    let points = routeStart ?? route(wire)
                    if points.count > 1 {
                        ForEach(0..<(points.count - 1), id: \.self) { index in
                            let a = points[index], b = points[index + 1]
                            if hypot(b.x - a.x, b.y - a.y) > 28 / max(model.zoom, 0.2) {
                                segmentHandle(wire.id, index: index, a: a, b: b)
                            }
                        }
                    }
                }
                if let key = hoverPin, model.mode == "Wire",
                   let point = WireRouting.endpoint(key, parts: visibleParts)?.point {
                    Text(model.endpointTitle(key))
                        .font(.system(size: 11 / max(model.zoom, 0.4), weight: .medium))
                        .padding(5 / max(model.zoom, 0.4))
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                        .position(x: point.x, y: point.y - 20 / max(model.zoom, 0.4))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 1400, height: 1000, alignment: .topLeading)
            .scaleEffect(model.zoom, anchor: .topLeading)
            .offset(model.pan)
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
            .onContinuousHover { phase in
                guard model.pendingPin != nil else {
                    if pointer != nil { pointer = nil }
                    return
                }
                switch phase {
                case .active(let point):
                    pointer = CGPoint(x: (point.x - model.pan.width) / model.zoom,
                                      y: (point.y - model.pan.height) / model.zoom)
                case .ended: pointer = nil
                }
            }
            .onAppear { model.canvasSize = geometry.size; fit(in: geometry.size) }
            .onChange(of: geometry.size) { _, size in model.canvasSize = size; fit(in: size) }
            .onChange(of: model.fitRequest) { _, _ in fit(in: geometry.size) }
            .simultaneousGesture(MagnifyGesture()
                .onChanged { value in
                    if magnificationStart == nil { magnificationStart = model.zoom }
                    let anchor = CGPoint(x: value.startAnchor.x * geometry.size.width,
                                         y: value.startAnchor.y * geometry.size.height)
                    model.zoomCanvas(to: (magnificationStart ?? model.zoom) * value.magnification, anchor: anchor)
                }
                .onEnded { _ in magnificationStart = nil })
            .onDrop(of: [ComponentDrag.type], delegate: ComponentDropDelegate(model: model, location: $dropLocation))
        }
        .clipped()
        .focusable()
        .focused($canvasFocused)
        .focusEffectDisabled()
        .onChange(of: model.selection) { _, selection in
            if selection != nil && model.mode == "Select" { canvasFocused = true }
        }
        .onKeyPress { press in
            guard canvasFocused, model.mode == "Select", model.selection != nil else { return .ignored }
            let key = press.key.character
            guard key == "\u{7f}" || key == "\u{8}" || key == "\u{f728}" else { return .ignored }
            model.deleteSelection()
            return .handled
        }
        .onDeleteCommand {
            if canvasFocused && model.mode == "Select" { model.deleteSelection() }
        }
        .background(Color(nsColor: .textBackgroundColor))
    }
    private func select(_ id: String?) {
        model.selection = id
        canvasFocused = true
    }
    private func wireTargets(_ wire: Wire) -> some View {
        let points = route(wire)
        return ForEach(0..<max(0, points.count - 1), id: \.self) { index in
            let a = points[index], b = points[index + 1]
            Rectangle().fill(.clear)
                .frame(width: max(abs(b.x - a.x), 16 / model.zoom),
                       height: max(abs(b.y - a.y), 16 / model.zoom))
                .contentShape(Rectangle())
                .onTapGesture { select(wire.id) }
                .contextMenu {
                    Button("Inspect wire") { model.mode = "Select"; select(wire.id) }
                    Button("Reconnect start") { model.selection = wire.id; model.reconnectWire(wire.id, start: true) }
                    Button("Reconnect end") { model.selection = wire.id; model.reconnectWire(wire.id, start: false) }
                    Menu("Wire color") {
                        ForEach(["orange", "red", "black", "green", "blue"], id: \.self) { color in
                            Button(color.capitalized) { model.updateWireColor(wire.id, color: color) }
                        }
                    }
                    Button("Auto route") { model.autoRoute(wire.id) }
                    Divider()
                    Button("Delete wire", role: .destructive) { model.selection = wire.id; model.deleteSelection() }
                }
                .position(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        }
        .allowsHitTesting(model.mode == "Select")
    }
    private func nearestHole(in part: Part, at point: CGPoint) -> String? {
        var best: CGFloat = 6, result: String?
        for label in holes {
            for row in 1...30 {
                let hole = part.hole(label, row)
                let distance = hypot(point.x - hole.x, point.y - hole.y)
                if distance < best { best = distance; result = part.id + ":hole:" + label + String(row) }
            }
        }
        return result
    }
    private func nearestWire(to point: CGPoint) -> String? {
        var best = 9 / max(model.zoom, 0.2)
        var result: String?
        for wire in model.circuit.wires where wire.color != "socket" {
            let points = route(wire)
            for (a, b) in zip(points, points.dropFirst()) {
                let distance = WireRouting.distance(point, to: a, b)
                if distance < best { best = distance; result = wire.id }
            }
        }
        return result
    }
    private func segmentHandle(_ id: String, index: Int, a: CGPoint, b: CGPoint) -> some View {
        let horizontal = abs(a.y - b.y) < 0.01
        return RoundedRectangle(cornerRadius: 3)
            .fill(Color(nsColor: .controlBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.accentColor, lineWidth: 1.5))
            .frame(width: horizontal ? 14 : 8, height: horizontal ? 8 : 14)
            .frame(width: 24 / model.zoom, height: 24 / model.zoom)
            .contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    if routeStart == nil {
                        guard let wire = model.circuit.wires.first(where: { $0.id == id }) else { return }
                        routeStart = WireRouting.route(wire, parts: visibleParts)
                        routeWireID = id
                        routeHandleIndex = index
                    }
                    guard let start = routeStart else { return }
                    let movement = (horizontal ? value.translation.height : value.translation.width) / model.zoom
                    routeOffset = movement
                    routePreview = WireRouting.moveSegment(start, index: index, offset: movement)
                }
                .onEnded { _ in
                    if let points = routePreview, points.count >= 2 {
                        model.change { doc in
                            if let i = doc.wires.firstIndex(where: { $0.id == id }) {
                                doc.wires[i].waypoints = points.dropFirst().dropLast().map(WirePoint.init)
                            }
                        }
                    }
                    routePreview = nil; routeStart = nil; routeWireID = nil
                    routeHandleIndex = nil; routeOffset = 0
                })
            .position(x: (a.x + b.x) / 2 + (routeHandleIndex == index && !horizontal ? routeOffset : 0),
                      y: (a.y + b.y) / 2 + (routeHandleIndex == index && horizontal ? routeOffset : 0))
            .help(horizontal ? "Drag up or down to adjust this wire" : "Drag left or right to adjust this wire")
    }
    private func fit(in size: CGSize) {
        guard size.width > 0, size.height > 0, !model.circuit.parts.isEmpty else { return }
        var bounds = CGRect.null
        for part in model.circuit.parts {
            let half = max(part.size.width, part.size.height) / 2
            bounds = bounds.union(CGRect(x: part.x - half, y: part.y - half, width: half * 2, height: half * 2))
        }
        let scale = min(1.2, max(0.2, min((size.width - 24) / max(1, bounds.width), (size.height - 24) / max(1, bounds.height))))
        model.zoom = scale
        model.pan = CGSize(width: (size.width - bounds.width * scale) / 2 - bounds.minX * scale,
                           height: (size.height - bounds.height * scale) / 2 - bounds.minY * scale)
    }
    private func wireColor(_ color: String) -> Color {
        switch color {
        case "red": return .red
        case "black": return .gray
        case "green": return .green
        case "blue": return .blue
        default: return .orange
        }
    }
}

struct PartDrawing: View {
    let part: Part
    let level: Double
    let levels: [String: Double]
    var body: some View {
        ZStack {
            switch part.kind {
            case .custom:
                CustomPartDrawing(part: part)
            case _ where part.schematic:
                BuiltinSchematic(part: part)
            case .uno:
                RoundedRectangle(cornerRadius: 9).fill(Color(red: 0.03, green: 0.38, blue: 0.40))
                VStack(spacing: 8) {
                    Text("ARDUINO").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1)
                    Text("UNO").font(.system(size: 25, weight: .heavy, design: .rounded))
                    RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.8)).frame(width: 55, height: 24)
                    Text("ATmega328P").font(.system(size: 8, design: .monospaced))
                }.foregroundStyle(.white)
                pinLabels
            case .breadboard:
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.86))
                Canvas { ctx, _ in
                    for label in ["plus","minus","A","B","C","D","E","F","G","H","I","J","plus2","minus2"] {
                        for row in 1...30 {
                            let p = part.hole(label, row)
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x-2.1, y: p.y-2.1, width: 4.2, height: 4.2)), with: .color(.gray))
                        }
                    }
                    for (y, color) in [(5.0, Color.red), (29.0, Color.blue), (153.0, Color.red)] {
                        var line = Path(); line.move(to: CGPoint(x: 14, y: y)); line.addLine(to: CGPoint(x: 325, y: y))
                        ctx.stroke(line, with: .color(color), lineWidth: 1)
                    }
                }
            case .led, .rgb:
                VStack(spacing: 3) {
                    Circle().fill(part.kind == .rgb ? Color(red: levels[part.id + ":R"] ?? 0, green: levels[part.id + ":G"] ?? 0, blue: levels[part.id + ":B"] ?? 0) : Color.red.opacity(0.18 + 0.82 * level))
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 1)).frame(width: 30, height: 30)
                    Text(part.kind == .rgb ? "RGB" : "LED").font(.system(size: 9, weight: .semibold))
                }
            case .resistor:
                VStack(spacing: 3) {
                    Capsule().fill(Color(red: 0.79, green: 0.67, blue: 0.48)).frame(width: 43, height: 16)
                        .overlay(HStack(spacing: 4) { ForEach([Color.red, .red, .brown, .yellow], id: \.self) { c in Rectangle().fill(c).frame(width: 3, height: 13) } })
                    Text("\(Int(part.value)) Ω").font(.system(size: 9, design: .monospaced))
                }
            case .button:
                RoundedRectangle(cornerRadius: 5).fill(.gray.opacity(0.5)).frame(width: 37, height: 35)
                Circle().fill(part.pressed ? Color.orange : Color.black).frame(width: 21, height: 21)
            case .pot:
                VStack { Circle().fill(.gray.gradient).frame(width: 35, height: 35)
                        .overlay { Capsule().fill(.white).frame(width: 3, height: 15).offset(y: -8).rotationEffect(.degrees(part.value * 2.7 - 135)) }
                    Text("\(Int(part.value))%").font(.caption2) }
            default:
                RoundedRectangle(cornerRadius: 7).fill(part.kind == .relay ? Color.blue.opacity(0.75) : Color.gray.opacity(0.2))
                VStack(spacing: 3) {
                    Image(systemName: part.kind == .buzzer ? "speaker.wave.2" : "bolt.circle")
                    Text(part.kind.title).font(.system(size: 10, weight: .semibold))
                }.foregroundStyle(part.kind == .relay ? Color.white : Color.primary)
                pinLabels
            }
        }
        .frame(width: part.size.width, height: part.size.height)
    }
    private var pinLabels: some View {
        ZStack(alignment: .topLeading) {
            ForEach(part.pins, id: \.self) { pin in
                if let p = part.localPin(pin) {
                    Text(pin).font(.system(size: 7, weight: .medium, design: .monospaced))
                        .foregroundStyle(part.kind == .uno ? .white : .primary)
                        .position(x: p.x < part.size.width / 2 ? 15 : part.size.width - 15, y: p.y)
                }
            }
        }.allowsHitTesting(false)
    }
}
