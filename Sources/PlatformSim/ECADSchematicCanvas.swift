import AppKit
import SwiftUI
import ECADCore

enum SchematicTool: String, CaseIterable {
    case select = "Select", wire = "Wire", label = "Label", bus = "Bus", entry = "Bus Entry"
    case port = "Port", power = "Power", ground = "Ground", junction = "Junction", text = "Text"
    case sheet = "Sheet", place = "Place"
}
enum SchematicSelection: Equatable, Hashable {
    case component(UUID), pin(PinReference), wire(UUID), junction(UUID), port(UUID)
    case sheet(UUID), label(UUID), bus(UUID), busEntry(UUID), textNote(UUID)

    var componentID: UUID? {
        switch self {
        case let .component(id): return id
        case let .pin(pin): return pin.componentID
        default: return nil
        }
    }
}

struct ECADSchematicCanvas: NSViewRepresentable {
    var store: ECADProjectStore
    var editor: SchematicEditorState
    var enterSheet: (UUID) -> Void
    var dropPayload: (String, ECADPoint) -> Void

    func makeNSView(context: Context) -> SchematicCanvasView {
        let v = SchematicCanvasView()
        v.store = store
        v.editor = editor
        v.applyEditorState()
        v.fitRequest = editor.fitRequest
        v.focusRequest = editor.focusRequest
        v.zoomRequest = editor.zoomRequest
        v.zoomToSelectionRequest = editor.zoomToSelectionRequest
        return v
    }
    func updateNSView(_ view: SchematicCanvasView, context: Context) {
        view.store = store
        view.editor = editor
        view.enterSheet = enterSheet
        view.dropPayload = dropPayload
        view.applyEditorState()
        if view.displayedSheet != editor.sheet {
            view.displayedSheet = editor.sheet
            view.fit()
        }
        if view.fitRequest != editor.fitRequest {
            view.fitRequest = editor.fitRequest
            view.fit()
        }
        if view.focusRequest != editor.focusRequest {
            view.focusRequest = editor.focusRequest
            if let p = store.probe?.schematicCenter { view.focus(on: p) }
        }
        if view.zoomRequest != editor.zoomRequest {
            let delta = editor.zoomRequest - view.zoomRequest
            view.zoomRequest = editor.zoomRequest
            view.zoomBy(pow(1.2, Double(delta)))
        }
        if view.zoomToSelectionRequest != editor.zoomToSelectionRequest {
            view.zoomToSelectionRequest = editor.zoomToSelectionRequest
            view.zoomToSelection()
        }
        view.needsDisplay = true
    }
}

@MainActor final class SchematicCanvasView: NSView {
    var store: ECADProjectStore?
    var editor: SchematicEditorState?
    var enterSheet: (UUID) -> Void = { _ in }
    var dropPayload: (String, ECADPoint) -> Void = { _, _ in }
    var displayedSheet: UUID?
    var fitRequest = -1
    var focusRequest = 0
    var zoomRequest = 0
    var zoomToSelectionRequest = 0
    private var center = ECADPoint(x: 35, y: 25)
    private var scale = 10.0
    private var pointer: ECADPoint?
    private var wireStart: ECADPoint?
    private var waypoints: [ECADPoint] = []
    private var busStart: ECADPoint?
    private var entryStart: ECADPoint?
    private var dragItems: Set<SchematicSelection> = []
    private var dragOrigin: ECADPoint?
    private var dragOriginal: ECADDocument?
    private var preview: ECADDocument?
    private var marqueeStart: ECADPoint?
    private var marqueeCurrent: ECADPoint?
    private var marqueeAdditive = false
    private var marqueeBase: Set<SchematicSelection> = []
    private var panOrigin: NSPoint?
    private var panCenter: ECADPoint?
    private var spaceDown = false
    private var tracking: NSTrackingArea?
    private var lastTool: SchematicTool = .select
    private var cachedDocument: ECADDocument?
    private var cachedPaths: [UUID: [ECADPoint]] = [:]
    private var cachedIssues: [ECADIssue] = []
    private var dropPreview: ECADPoint?
    private var didInitialFit = false

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Editor bindings

    private var sheet: UUID { editor?.sheet ?? ECADSheet.rootID }
    private var tool: SchematicTool { editor?.tool ?? .select }
    private var snapStep: Double { editor?.grid ?? 2.54 }
    private var snapEnabled: Bool { editor?.snapEnabled ?? true }
    private var gridVisible: Bool { editor?.gridVisible ?? true }
    private var showIssues: Bool { editor?.showIssues ?? true }

    func applyEditorState() {
        guard let editor else { return }
        if lastTool != editor.tool {
            wireStart = nil; waypoints = []; busStart = nil; entryStart = nil
            lastTool = editor.tool
        }
        window?.invalidateCursorRects(for: self)
    }
    private func setTool(_ value: SchematicTool) { editor?.tool = value; needsDisplay = true }
    private func setStatus(_ value: String) { editor?.status = value }

    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        layer.masksToBounds = true
        return layer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        registerForDraggedTypes([NSPasteboard.PasteboardType(ComponentDrag.type.identifier), .string])
        psClipBackingLayerToBounds()
        window?.invalidateCursorRects(for: self)
    }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
        super.updateTrackingAreas()
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: tool == .select ? .arrow : .crosshair)
    }
    override func layout() {
        super.layout()
        psClipBackingLayerToBounds()
        guard !didInitialFit, bounds.width > 40, bounds.height > 40 else { return }
        didInitialFit = true
        if let editor, let c = editor.camera.center, let s = editor.camera.scale, editor.camera.sheet == editor.sheet {
            center = c; scale = min(40, max(2, s))
        } else {
            fit()
        }
    }

    private var doc: ECADDocument { preview ?? store?.document ?? .init() }
    private func screen(_ p: ECADPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x - center.x) * scale, y: bounds.midY + (p.y - center.y) * scale)
    }
    private func world(_ p: CGPoint) -> ECADPoint {
        .init(x: center.x + (Double(p.x) - Double(bounds.midX)) / scale,
              y: center.y + (Double(p.y) - Double(bounds.midY)) / scale)
    }
    private func snapped(_ p: ECADPoint) -> ECADPoint {
        guard snapEnabled else { return p }
        return ECADCanvasGeometry.snap(p, step: snapStep)
    }
    private var tolerance: Double { 9 / scale }

    private func persistCamera() {
        guard let editor else { return }
        editor.camera.center = center
        editor.camera.scale = scale
        editor.camera.sheet = sheet
    }

    func fit() {
        guard bounds.width > 40, bounds.height > 40 else { return }
        let d = store?.document ?? .init()
        var points: [ECADPoint] = []
        for c in d.components where c.sheetID == sheet {
            points.append(c.schematicPosition)
            points += c.symbol.pins.map { c.schematicWorld($0.position) }
            for g in c.symbol.graphics { points += graphicPoints(g).map(c.schematicWorld) }
        }
        points += ECADCanvasGeometry.endpoints(in: d, sheet: sheet).compactMap { ECADCanvasGeometry.point($0, in: d) }
        points += d.textNotes.filter { $0.sheetID == sheet }.map(\.position)
        for b in d.buses where b.sheetID == sheet { points += b.points }
        for s in d.sheets where s.parentID == sheet {
            points += [s.position, .init(x: s.position.x + 30, y: s.position.y + 15)]
        }
        guard let first = points.first else {
            center = .init(x: 25, y: 20); scale = 10
            persistCamera(); needsDisplay = true; return
        }
        let minX = points.map(\.x).min() ?? first.x, maxX = points.map(\.x).max() ?? first.x
        let minY = points.map(\.y).min() ?? first.y, maxY = points.map(\.y).max() ?? first.y
        center = .init(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        scale = min(18, max(2, min(Double(bounds.width - 100) / max(12, maxX - minX),
                                    Double(bounds.height - 100) / max(12, maxY - minY))))
        persistCamera(); needsDisplay = true
    }
    private func graphicPoints(_ g: ECADGraphic) -> [ECADPoint] {
        switch g {
        case let .line(a, b), let .rectangle(a, b), let .ellipse(a, b): return [a, b]
        case let .arc(a, b, c): return [a, b, c]
        case let .polyline(p): return p
        case let .text(_, p): return [p]
        }
    }
    private func zoom(_ factor: Double, at p: CGPoint) {
        let before = world(p)
        scale = min(40, max(2, scale * factor))
        let after = world(p)
        center.x += before.x - after.x; center.y += before.y - after.y
        persistCamera(); needsDisplay = true
    }
    func zoomBy(_ factor: Double) { zoom(factor, at: CGPoint(x: bounds.midX, y: bounds.midY)) }
    func focus(on point: ECADPoint) { center = point; persistCamera(); needsDisplay = true }

    // MARK: Selection

    private func isSelected(_ item: SchematicSelection) -> Bool {
        guard let editor else { return false }
        return editor.multiSelection.contains(item) || editor.selection == item
    }
    private func syncProbe() {
        guard let editor, let store else { return }
        switch editor.selection {
        case let .component(id): store.select(.component(id), from: .schematic)
        case let .pin(p): store.select(.pin(p), from: .schematic)
        case let .wire(id):
            if let w = doc.wires.first(where: { $0.id == id }),
               let pin = ECADCanvasGeometry.connectedPin(from: w.from, in: doc),
               let net = store.nets.values.first(where: { $0.pins.contains(pin) }) {
                store.select(.net(net.name), from: .schematic)
            } else { store.select(nil, from: .schematic) }
        default: store.select(nil, from: .schematic)
        }
    }
    private func applySelection(_ items: Set<SchematicSelection>, primary: SchematicSelection?) {
        guard let editor else { return }
        editor.setSelection(items, primary: primary)
        syncProbe()
        needsDisplay = true
    }
    private func selectOnly(_ item: SchematicSelection?) {
        guard let editor else { return }
        editor.selectOnly(item)
        syncProbe()
        needsDisplay = true
    }
    private func edit(_ action: (inout ECADDocument) throws -> Void) {
        do { try store?.update(action); setStatus("Ready") }
        catch { setStatus(error.localizedDescription) }
        needsDisplay = true
    }

    // MARK: Drawing

    private func stroke(_ points: [ECADPoint], color: NSColor, width: CGFloat = 1.5, dash: [CGFloat]? = nil) {
        guard let first = points.first else { return }
        let path = NSBezierPath(); path.move(to: screen(first))
        for p in points.dropFirst() { path.line(to: screen(p)) }
        path.lineWidth = width
        if let dash { path.setLineDash(dash, count: dash.count, phase: 0) }
        color.setStroke(); path.stroke()
    }
    private func dot(_ p: ECADPoint, radius: CGFloat, color: NSColor, fill: Bool = true) {
        let q = screen(p), path = NSBezierPath(ovalIn: CGRect(x: q.x - radius, y: q.y - radius, width: radius * 2, height: radius * 2))
        color.set()
        if fill { path.fill() } else { path.lineWidth = 1.5; path.stroke() }
    }
    private func text(_ value: String, at p: ECADPoint, color: NSColor = .labelColor, size: CGFloat = 11,
                      rightAligned: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .medium), .foregroundColor: color]
        var q = screen(p)
        if rightAligned { q.x -= (value as NSString).size(withAttributes: attrs).width }
        (value as NSString).draw(at: q, withAttributes: attrs)
    }
    private func drawGraphic(_ g: ECADGraphic, component c: ECADComponent, color: NSColor, width: CGFloat = 1.5) {
        func w(_ p: ECADPoint) -> ECADPoint { c.schematicWorld(p) }
        switch g {
        case let .line(a, b): stroke([w(a), w(b)], color: color, width: width)
        case let .rectangle(a, b):
            stroke([w(a), w(.init(x: b.x, y: a.y)), w(b), w(.init(x: a.x, y: b.y)), w(a)], color: color, width: width)
        case let .ellipse(a, b):
            let cx = (a.x + b.x) / 2, cy = (a.y + b.y) / 2, rx = abs(b.x - a.x) / 2, ry = abs(b.y - a.y) / 2
            let pts = (0...48).map { i -> ECADPoint in
                let t = Double(i) * 2 * Double.pi / 48
                return w(.init(x: cx + rx * cos(t), y: cy + ry * sin(t)))
            }
            stroke(pts, color: color, width: width)
        case let .arc(a, b, c):
            stroke(arcPoints(a, b, c).map(w), color: color, width: width)
        case let .polyline(p): stroke(p.map(w), color: color, width: width)
        case let .text(t, p): text(t, at: w(p), color: color)
        }
    }
    private func arcPoints(_ a: ECADPoint, _ b: ECADPoint, _ c: ECADPoint) -> [ECADPoint] {
        let d = 2 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y))
        guard abs(d) > 0.000001 else { return [a, b, c] }
        let aa = a.x * a.x + a.y * a.y, bb = b.x * b.x + b.y * b.y, cc = c.x * c.x + c.y * c.y
        let x = (aa * (b.y - c.y) + bb * (c.y - a.y) + cc * (a.y - b.y)) / d
        let y = (aa * (c.x - b.x) + bb * (a.x - c.x) + cc * (b.x - a.x)) / d
        let start = atan2(a.y - y, a.x - x), mid = atan2(b.y - y, b.x - x), end = atan2(c.y - y, c.x - x)
        func positive(_ t: Double) -> Double {
            let r = t.truncatingRemainder(dividingBy: 2 * .pi)
            return r < 0 ? r + 2 * .pi : r
        }
        let sweep = positive(mid - start) <= positive(end - start) ? positive(end - start) : -positive(start - end)
        let radius = hypot(a.x - x, a.y - y)
        return (0...32).map { i in
            let angle = start + sweep * Double(i) / 32
            return .init(x: x + radius * cos(angle), y: y + radius * sin(angle))
        }
    }

    private func drawGrid() {
        guard gridVisible else { return }
        let base = snapStep > 0 ? snapStep : 2.54
        var mult = 1.0
        while base * mult * scale < 7.5 && mult < 4096 { mult *= 2 }
        let spacing = base * mult * scale
        let origin = screen(.init(x: 0, y: 0))
        let dots = NSBezierPath()
        let firstX = origin.x + ceil((0 - origin.x) / spacing) * spacing
        let firstY = origin.y + ceil((0 - origin.y) / spacing) * spacing
        var x = firstX
        while x <= bounds.maxX {
            var y = firstY
            while y <= bounds.maxY {
                dots.appendRect(CGRect(x: x - 0.7, y: y - 0.7, width: 1.4, height: 1.4))
                y += spacing
            }
            x += spacing
        }
        PSColor.gridDot.setFill(); dots.fill()
        // Origin axes for orientation.
        let axes = NSBezierPath()
        if origin.x >= 0 && origin.x <= bounds.maxX {
            axes.move(to: CGPoint(x: origin.x, y: 0)); axes.line(to: CGPoint(x: origin.x, y: bounds.maxY))
        }
        if origin.y >= 0 && origin.y <= bounds.maxY {
            axes.move(to: CGPoint(x: 0, y: origin.y)); axes.line(to: CGPoint(x: bounds.maxX, y: origin.y))
        }
        axes.lineWidth = 1
        PSColor.gridMajor.setStroke(); axes.stroke()
    }

    private func selectionOutline(_ rect: CGRect, color: NSColor, dash: [CGFloat]? = nil) {
        let p = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
        p.lineWidth = 1
        if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
        color.setStroke(); p.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        PSColor.canvas.setFill(); dirtyRect.fill()
        drawGrid()
        let d = doc
        if cachedDocument != d {
            cachedDocument = d
            cachedPaths = ECADCanvasGeometry.routedPaths(in: d)
            if let store { cachedIssues = ECADERC.check(store.snapshot) }
        }
        let ink = PSColor.canvasInk, wireColor = NSColor.systemTeal
        let accent = NSColor.controlAccentColor
        let probeIDs = store?.probe?.componentIDs ?? []

        // Wires
        for w in d.wires where ECADCanvasGeometry.sheet(w.from, in: d) == sheet {
            let selected = isSelected(.wire(w.id))
            stroke(cachedPaths[w.id] ?? [], color: selected ? accent : wireColor, width: selected ? 2.8 : 1.5)
        }
        // Buses & entries
        for b in d.buses where b.sheetID == sheet {
            let selected = isSelected(.bus(b.id))
            stroke(b.points, color: selected ? accent : .systemIndigo, width: selected ? 4.5 : 3.5)
            if let p = b.points.first { text(b.name, at: .init(x: p.x, y: p.y - 2), color: .systemIndigo) }
        }
        for e in d.busEntries {
            guard let b = d.buses.first(where: { $0.id == e.busID }), b.sheetID == sheet,
                  let p = ECADCanvasGeometry.point(e.endpoint, in: d) else { continue }
            let selected = isSelected(.busEntry(e.id))
            stroke([p, e.position], color: selected ? accent : .systemIndigo, width: selected ? 3 : 2)
            text(e.signal, at: p, color: .systemIndigo)
        }
        // Components
        for c in d.components where c.sheetID == sheet {
            let selected = isSelected(.component(c.id))
            let probed = probeIDs.contains(c.id)
            let color: NSColor = selected ? accent : (probed ? .systemOrange : ink)
            for g in c.symbol.graphics { drawGraphic(g, component: c, color: color, width: selected ? 2.1 : 1.5) }
            let pts = c.symbol.pins.map { c.schematicWorld($0.position) } + c.symbol.graphics.flatMap { graphicPoints($0).map(c.schematicWorld) }
            let top = pts.map(\.y).min() ?? c.schematicPosition.y
            let left = pts.map(\.x).min() ?? c.schematicPosition.x
            text(c.designator + "  " + c.value, at: .init(x: left, y: top - 4.5), color: color, size: 10.5)
            for p in c.symbol.pins {
                let a = p.angle * .pi / 180
                let start = c.schematicWorld(p.position)
                let end = c.schematicWorld(.init(x: p.position.x + cos(a) * p.length, y: p.position.y - sin(a) * p.length))
                stroke([start, end], color: color, width: selected ? 2 : 1.5)
                let pinSelected = isSelected(.pin(PinReference(c.id, p.pinNumber)))
                dot(start, radius: pinSelected ? 4 : 2.6, color: pinSelected ? accent : wireColor)
                if c.symbol.pins.count > 2 {
                    let angle = (p.angle - c.schematicRotation) * .pi / 180
                    let fromLeft = cos(angle) >= 0
                    text(p.pinName, at: .init(x: end.x + (fromLeft ? 0.4 : -0.4), y: end.y - 0.8),
                         color: color, size: 9, rightAligned: !fromLeft)
                }
            }
            if selected, let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(),
               let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max() {
                let a = screen(.init(x: x0 - 1.2, y: y0 - 1.8)), b = screen(.init(x: x1 + 1.2, y: y1 + 7.0))
                selectionOutline(CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)),
                                 color: accent.withAlphaComponent(0.55), dash: [4, 3])
            }
        }
        // Junctions, ports, sheets, labels
        for j in d.junctions where j.sheetID == sheet {
            dot(j.position, radius: isSelected(.junction(j.id)) ? 4.5 : 3.3, color: isSelected(.junction(j.id)) ? accent : wireColor)
        }
        for p in d.ports where p.sheetID == sheet {
            let selected = isSelected(.port(p.id))
            let color: NSColor = p.scope == .globalPower ? .systemRed : .systemBlue
            dot(p.position, radius: selected ? 5.5 : 4, color: selected ? accent : color)
            text(p.name, at: .init(x: p.position.x + 0.8, y: p.position.y - 1.5), color: selected ? accent : color)
        }
        for s in d.sheets where s.parentID == sheet {
            let entries = d.sheetEntries.filter { $0.childSheetID == s.id }
            let h = max(8, Double(entries.count + 1) * 2.54)
            let p = s.position
            let selected = isSelected(.sheet(s.id))
            let color: NSColor = selected ? accent : .systemBlue
            let rect = [p, .init(x: p.x + 30, y: p.y), .init(x: p.x + 30, y: p.y + h), .init(x: p.x, y: p.y + h), p]
            if selected {
                let a = screen(.init(x: p.x, y: p.y)), b = screen(.init(x: p.x + 30, y: p.y + h))
                NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
                CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).fill()
            }
            stroke(rect, color: color, width: selected ? 2.2 : 1.5)
            text(s.name, at: .init(x: p.x + 1, y: p.y + 0.5), color: color)
            for e in entries {
                let entrySelected = isSelected(.sheet(s.id))
                dot(e.position, radius: entrySelected ? 3.6 : 2.8, color: entrySelected ? accent : wireColor)
                if let port = d.ports.first(where: { $0.id == e.portID }) {
                    text(port.name, at: .init(x: e.position.x - 7, y: e.position.y - 1), color: color, size: 9)
                }
            }
        }
        for l in d.labels where l.sheetID == sheet {
            if let p = ECADCanvasGeometry.point(l.endpoint, in: d) {
                let selected = isSelected(.label(l.id))
                text(l.name, at: .init(x: p.x + 0.5, y: p.y - 2), color: selected ? accent : .systemGreen, size: 10.5)
            }
        }
        // Free-standing text notes
        for note in d.textNotes where note.sheetID == sheet {
            let selected = isSelected(.textNote(note.id))
            let rect = noteScreenRect(note)
            if selected {
                selectionOutline(rect.insetBy(dx: -4, dy: -3), color: accent.withAlphaComponent(0.55), dash: [4, 3])
            }
            text(note.text, at: note.position, color: selected ? accent : ink, size: 11)
        }
        // ERC markers
        if store != nil && showIssues {
            for issue in cachedIssues where issue.sheetID == sheet {
                guard let pin = issue.pin, let p = ECADCanvasGeometry.point(.pin(pin), in: d) else { continue }
                let q = screen(p), zig = NSBezierPath()
                zig.move(to: CGPoint(x: q.x - 7, y: q.y + 6))
                for i in 1...7 { zig.line(to: CGPoint(x: q.x - 7 + CGFloat(i) * 2, y: q.y + 6 + (i % 2 == 0 ? 0 : 2))) }
                NSColor.systemRed.setStroke(); zig.lineWidth = 1.4; zig.stroke()
            }
        }
        // Active tool previews
        if let p = pointer, tool != .select {
            let q = screen(snapped(p))
            NSColor.secondaryLabelColor.setStroke()
            let cross = NSBezierPath(); cross.move(to: CGPoint(x: q.x - 8, y: q.y)); cross.line(to: CGPoint(x: q.x + 8, y: q.y))
            cross.move(to: CGPoint(x: q.x, y: q.y - 8)); cross.line(to: CGPoint(x: q.x, y: q.y + 8)); cross.stroke()
            if tool == .wire, let start = wireStart {
                stroke(ECADCanvasGeometry.orthogonal([start] + waypoints + [snapped(p)]), color: wireColor, width: 2, dash: [5, 4])
            }
            if let start = busStart { stroke([start, snapped(p)], color: .systemIndigo, width: 3, dash: [5, 4]) }
            if tool == .entry, let start = entryStart { stroke([start, p], color: .systemIndigo, width: 2, dash: [5, 4]) }
            if tool == .ground { dot(snapped(p), radius: 4, color: .systemRed) }
            if tool == .text {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                                                             .foregroundColor: NSColor.secondaryLabelColor]
                ("Text" as NSString).draw(at: q, withAttributes: attrs)
            }
        }
        // Marquee
        if let a = marqueeStart, let b = marqueeCurrent {
            let p = screen(a), q = screen(b)
            let rect = CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(q.x - p.x), height: abs(q.y - p.y))
            accent.withAlphaComponent(0.10).setFill(); rect.fill()
            let outline = NSBezierPath(rect: rect); outline.lineWidth = 1
            accent.withAlphaComponent(0.85).setStroke(); outline.stroke()
        }
        // Library drop preview
        if let p = dropPreview {
            let q = screen(p)
            let ring = NSBezierPath(ovalIn: CGRect(x: q.x - 9, y: q.y - 9, width: 18, height: 18))
            ring.lineWidth = 1.5; accent.setStroke(); ring.stroke()
            let cross = NSBezierPath()
            cross.move(to: CGPoint(x: q.x - 13, y: q.y)); cross.line(to: CGPoint(x: q.x + 13, y: q.y))
            cross.move(to: CGPoint(x: q.x, y: q.y - 13)); cross.line(to: CGPoint(x: q.x, y: q.y + 13))
            cross.lineWidth = 1; accent.setStroke(); cross.stroke()
        }
    }

    // MARK: Hit testing

    private func eventPoint(_ e: NSEvent) -> ECADPoint { world(convert(e.locationInWindow, from: nil)) }
    private func hit(_ p: ECADPoint) -> SchematicSelection? {
        let d = doc
        let screenPoint = screen(p)
        for note in d.textNotes where note.sheetID == sheet {
            if noteScreenRect(note).insetBy(dx: -4, dy: -3).contains(screenPoint) { return .textNote(note.id) }
        }
        for l in d.labels where l.sheetID == sheet {
            if let q = ECADCanvasGeometry.point(l.endpoint, in: d), ECADCanvasGeometry.distance(p, q) <= tolerance { return .label(l.id) }
        }
        if let end = ECADCanvasGeometry.nearestEnd(p, in: d, sheet: sheet, tolerance: tolerance * 0.7) {
            switch end {
            case let .pin(pin): return .pin(pin)
            case let .junction(id): return .junction(id)
            case let .port(id): return .port(id)
            case let .sheetEntry(id):
                return d.sheetEntries.first(where: { $0.id == id }).map { .sheet($0.childSheetID) }
            }
        }
        for s in d.sheets where s.parentID == sheet {
            let n = d.sheetEntries.filter { $0.childSheetID == s.id }.count
            if p.x >= s.position.x && p.x <= s.position.x + 30 && p.y >= s.position.y && p.y <= s.position.y + max(8, Double(n + 1) * 2.54) {
                return .sheet(s.id)
            }
        }
        for c in d.components where c.sheetID == sheet {
            let points = c.symbol.pins.map { c.schematicWorld($0.position) } + c.symbol.graphics.flatMap { graphicPoints($0).map(c.schematicWorld) }
            if let x0 = points.map(\.x).min(), let x1 = points.map(\.x).max(),
               let y0 = points.map(\.y).min(), let y1 = points.map(\.y).max(),
               p.x >= x0 - 0.5 && p.x <= x1 + 0.5 && p.y >= y0 - 1 && p.y <= y1 + 1 { return .component(c.id) }
        }
        for b in d.buses where b.sheetID == sheet {
            for i in 0..<(b.points.count - 1) where ECADCanvasGeometry.distance(p, ECADCanvasGeometry.project(p, b.points[i], b.points[i + 1])) <= tolerance {
                return .bus(b.id)
            }
        }
        for e in d.busEntries {
            if let q = ECADCanvasGeometry.point(e.endpoint, in: d),
               ECADCanvasGeometry.distance(p, ECADCanvasGeometry.project(p, q, e.position)) <= tolerance { return .busEntry(e.id) }
        }
        if let w = ECADCanvasGeometry.nearestWire(p, in: d, sheet: sheet, tolerance: tolerance) { return .wire(d.wires[w.wire].id) }
        return nil
    }

    private func noteScreenRect(_ note: ECADTextNote) -> CGRect {
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)]
        let size = (note.text as NSString).size(withAttributes: attrs)
        let q = screen(note.position)
        return CGRect(x: q.x, y: q.y, width: max(size.width, 12), height: max(size.height, 12))
    }

    private func isMovable(_ item: SchematicSelection) -> Bool {
        switch item {
        case .component, .junction, .port, .sheet, .textNote: return true
        default: return false
        }
    }

    private func marqueeItems(in rect: ECADRect) -> Set<SchematicSelection> {
        let d = doc
        var found = Set<SchematicSelection>()
        func inside(_ p: ECADPoint) -> Bool {
            p.x >= rect.minX && p.x <= rect.maxX && p.y >= rect.minY && p.y <= rect.maxY
        }
        func intersects(_ a: ECADPoint, _ b: ECADPoint) -> Bool {
            if inside(a) || inside(b) { return true }
            // Segment vs axis-aligned rectangle using midpoint/end sampling plus edge checks.
            let edges = [
                (ECADPoint(x: rect.minX, y: rect.minY), ECADPoint(x: rect.maxX, y: rect.minY)),
                (ECADPoint(x: rect.maxX, y: rect.minY), ECADPoint(x: rect.maxX, y: rect.maxY)),
                (ECADPoint(x: rect.maxX, y: rect.maxY), ECADPoint(x: rect.minX, y: rect.maxY)),
                (ECADPoint(x: rect.minX, y: rect.maxY), ECADPoint(x: rect.minX, y: rect.minY))
            ]
            return edges.contains { segmentIntersects(a, b, $0.0, $0.1) }
        }
        for c in d.components where c.sheetID == sheet {
            let pts = c.symbol.pins.map { c.schematicWorld($0.position) } + c.symbol.graphics.flatMap { graphicPoints($0).map(c.schematicWorld) } + [c.schematicPosition]
            if let x0 = pts.map(\.x).min(), let x1 = pts.map(\.x).max(),
               let y0 = pts.map(\.y).min(), let y1 = pts.map(\.y).max(),
               x1 >= rect.minX && x0 <= rect.maxX && y1 >= rect.minY && y0 <= rect.maxY {
                found.insert(.component(c.id))
            }
        }
        for w in d.wires where ECADCanvasGeometry.sheet(w.from, in: d) == sheet {
            let path = cachedPaths[w.id] ?? ECADCanvasGeometry.path(w, in: d)
            if path.contains(where: inside) || zip(path, path.dropFirst()).contains(where: { intersects($0, $1) }) {
                found.insert(.wire(w.id))
            }
        }
        for j in d.junctions where j.sheetID == sheet && inside(j.position) { found.insert(.junction(j.id)) }
        for p in d.ports where p.sheetID == sheet && inside(p.position) { found.insert(.port(p.id)) }
        for l in d.labels where l.sheetID == sheet {
            if let p = ECADCanvasGeometry.point(l.endpoint, in: d), inside(p) { found.insert(.label(l.id)) }
        }
        for b in d.buses where b.sheetID == sheet {
            if b.points.contains(where: inside) { found.insert(.bus(b.id)) }
        }
        for note in d.textNotes where note.sheetID == sheet {
            let r = noteScreenRect(note)
            let topLeft = world(CGPoint(x: r.minX, y: r.minY)), bottomRight = world(CGPoint(x: r.maxX, y: r.maxY))
            if bottomRight.x >= rect.minX && topLeft.x <= rect.maxX &&
                bottomRight.y >= rect.minY && topLeft.y <= rect.maxY { found.insert(.textNote(note.id)) }
        }
        for e in d.busEntries {
            if let q = ECADCanvasGeometry.point(e.endpoint, in: d), inside(e.position) || inside(q) { found.insert(.busEntry(e.id)) }
            _ = e
        }
        for s in d.sheets where s.parentID == sheet {
            let n = d.sheetEntries.filter { $0.childSheetID == s.id }.count
            let h = max(8, Double(n + 1) * 2.54)
            if s.position.x + 30 >= rect.minX && s.position.x <= rect.maxX &&
                s.position.y + h >= rect.minY && s.position.y <= rect.maxY {
                found.insert(.sheet(s.id))
            }
        }
        return found
    }
    private func segmentIntersects(_ a: ECADPoint, _ b: ECADPoint, _ c: ECADPoint, _ d: ECADPoint) -> Bool {
        func cross(_ o: ECADPoint, _ p: ECADPoint, _ q: ECADPoint) -> Double {
            (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)
        }
        let d1 = cross(a, b, c), d2 = cross(a, b, d), d3 = cross(c, d, a), d4 = cross(c, d, b)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
    override func mouseMoved(with event: NSEvent) {
        pointer = eventPoint(event)
        if tool != .select { needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { pointer = nil; needsDisplay = true }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        window?.makeFirstResponder(self)
        let p = eventPoint(event), q = snapped(p)
        pointer = p
        if spaceDown || event.modifierFlags.contains(.option) { beginPan(event); return }
        if lastTool != tool {
            wireStart = nil; waypoints = []; busStart = nil; entryStart = nil; lastTool = tool
        }
        switch tool {
        case .select:
            let additive = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
            let hitItem = hit(p)
            if let hitItem {
                if additive {
                    editor.toggle(hitItem)
                    syncProbe()
                    needsDisplay = true
                    return
                }
                if !editor.multiSelection.contains(hitItem) {
                    selectOnly(hitItem)
                }
                if event.clickCount == 2, case let .sheet(id) = hitItem { enterSheet(id); return }
                if isMovable(hitItem) {
                    let movable = editor.multiSelection.filter(isMovable)
                    dragItems = movable.isEmpty ? [hitItem] : movable
                    dragOrigin = p
                    dragOriginal = store?.document
                }
            } else {
                if !additive { selectOnly(nil) }
                marqueeStart = p; marqueeCurrent = p
                marqueeAdditive = additive
                marqueeBase = additive ? editor.multiSelection : []
            }
        case .place:
            if let kind = editor.pendingKind {
                placePending(kind: kind, definition: nil, at: q)
            } else if let def = editor.pendingDefinition {
                placePending(kind: nil, definition: def, at: q)
            } else {
                setTool(.select)
            }
        case .wire:
            if let start = wireStart {
                let canFinish = ECADCanvasGeometry.nearestEnd(p, in: doc, sheet: sheet, tolerance: tolerance) != nil ||
                    ECADCanvasGeometry.nearestWire(p, in: doc, sheet: sheet, tolerance: tolerance) != nil
                if canFinish || event.clickCount >= 2 {
                    let mids = waypoints, targetSheet = sheet, tol = tolerance
                    edit { d in
                        let a = ECADCanvasGeometry.attach(start, in: &d, sheet: targetSheet, tolerance: tol)
                        let b = ECADCanvasGeometry.attach(canFinish ? p : q, in: &d, sheet: targetSheet, tolerance: tol)
                        guard a != b else { return }
                        d.wires.append(.init(from: a, to: b, points: mids))
                    }
                    wireStart = nil; waypoints = []
                } else {
                    waypoints.append(q)
                    setStatus("Click a pin or wire to finish. Double-click empty space to end.")
                }
            } else {
                wireStart = p; waypoints = []; setStatus("Click a destination or add a corner.")
            }
        case .label:
            guard let name = prompt("Net label") else { return }
            let id = sheet, tol = tolerance
            edit { d in
                let e = ECADCanvasGeometry.attach(p, in: &d, sheet: id, tolerance: tol)
                d.labels.append(.init(name: name, endpoint: e, sheetID: id))
            }
        case .ground:
            let id = sheet
            edit { $0.ports.append(.init(sheetID: id, name: "GND", scope: .globalPower, position: q)) }
            setStatus("Placed GND port")
        case .junction:
            let id = sheet
            edit { $0.junctions.append(.init(position: q, sheetID: id)) }
            setStatus("Placed junction")
        case .text:
            guard let value = prompt("Text note") else { return }
            let id = sheet
            edit { $0.textNotes.append(ECADTextNote(text: value, position: q, sheetID: id)) }
            setStatus("Placed text note")
        case .port, .power:
            guard let name = prompt(tool == .power ? "Global power name" : "Sheet port name",
                                    initial: tool == .power ? "GND" : "") else { return }
            let id = sheet, scope: PortScope = tool == .power ? .globalPower : .sheet
            edit { d in
                let port = ECADPort(sheetID: id, name: name, scope: scope, position: q)
                d.ports.append(port)
                if scope == .sheet, let s = d.sheets.first(where: { $0.id == id }), s.parentID != nil {
                    let count = d.sheetEntries.filter { $0.childSheetID == id }.count
                    d.sheetEntries.append(.init(childSheetID: id, portID: port.id,
                                                position: .init(x: s.position.x + 30, y: s.position.y + 5 + Double(count) * 2.54)))
                }
            }
        case .sheet:
            guard let name = prompt("New sheet name") else { return }
            let id = sheet
            edit { $0.sheets.append(.init(name: name, parentID: id, position: q)) }
        case .bus:
            if let start = busStart {
                guard let name = prompt("Bus name, such as SPI[0..3]") else { busStart = nil; return }
                let id = sheet
                edit { $0.buses.append(.init(sheetID: id, name: name, points: ECADCanvasGeometry.orthogonal([start, q]))) }
                busStart = nil
            } else { busStart = q; setStatus("Click the end of the bus.") }
        case .entry:
            if let start = entryStart {
                var nearest: (ECADBus, ECADPoint, Double)?
                for bus in doc.buses where bus.sheetID == sheet && bus.points.count >= 2 {
                    for i in 0..<(bus.points.count - 1) {
                        let q = ECADCanvasGeometry.project(p, bus.points[i], bus.points[i + 1])
                        let distance = ECADCanvasGeometry.distance(p, q)
                        if distance <= tolerance && distance < (nearest?.2 ?? .infinity) { nearest = (bus, q, distance) }
                    }
                }
                guard let (bus, anchor, _) = nearest else { setStatus("Click a bus to attach the entry."); return }
                let used = Set(doc.busEntries.filter { $0.busID == bus.id }.map(\.signal))
                let suggestion = bus.signals.first { !used.contains($0) } ?? bus.name
                guard let signal = prompt("Signal name", initial: suggestion) else { entryStart = nil; return }
                let id = sheet, tol = tolerance
                edit { d in
                    let e = ECADCanvasGeometry.attach(start, in: &d, sheet: id, tolerance: tol)
                    d.busEntries.append(.init(busID: bus.id, endpoint: e, signal: signal, position: anchor))
                }
                entryStart = nil
            } else { entryStart = p; setStatus("Click the destination bus.") }
        }
        needsDisplay = true
    }

    private func placePending(kind: PartKind?, definition: ComponentDefinition?, at point: ECADPoint) {
        guard let editor, let store else { return }
        do {
            var c: ECADComponent
            let document = store.document
            if let kind {
                let part = Part(kind, x: 0, y: 0)
                c = try ECADCatalog.component(part, designator: ECADCatalog.nextDesignator(kind, in: document), sheet: sheet)
            } else if let definition {
                c = try ECADComponentAdapter.component(from: definition,
                                                       designator: ECADCatalog.nextDesignator(.custom, in: document),
                                                       sheetID: sheet)
            } else { return }
            c.id = UUID(); c.schematicPosition = point
            try store.update { $0.components.append(c) }
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .select
            selectOnly(.component(c.id))
            setStatus("Placed " + c.designator)
        } catch { setStatus(error.localizedDescription) }
    }

    private func prompt(_ title: String, initial: String = "") -> String? {
        let alert = NSAlert(); alert.messageText = title
        let field = NSTextField(string: initial); field.frame = CGRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK"); alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let result = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private func beginPan(_ e: NSEvent) {
        panOrigin = convert(e.locationInWindow, from: nil); panCenter = center
    }
    override func otherMouseDown(with event: NSEvent) { beginPan(event) }
    override func otherMouseDragged(with event: NSEvent) { pan(event) }
    override func otherMouseUp(with event: NSEvent) { panOrigin = nil; panCenter = nil }
    private func pan(_ e: NSEvent) {
        guard let origin = panOrigin, let c = panCenter else { return }
        let p = convert(e.locationInWindow, from: nil)
        center = .init(x: c.x - Double(p.x - origin.x) / scale, y: c.y - Double(p.y - origin.y) / scale)
        persistCamera(); needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        if panOrigin != nil { pan(event); return }
        if marqueeStart != nil {
            marqueeCurrent = eventPoint(event)
            needsDisplay = true
            return
        }
        guard let origin = dragOrigin, let original = dragOriginal, !dragItems.isEmpty else { return }
        let p = eventPoint(event)
        let dx = p.x - origin.x, dy = p.y - origin.y
        var d = original
        func moved(_ old: ECADPoint) -> ECADPoint { snapped(.init(x: old.x + dx, y: old.y + dy)) }
        for item in dragItems {
            switch item {
            case let .component(id):
                if let i = d.components.firstIndex(where: { $0.id == id }) {
                    d.components[i].schematicPosition = moved(d.components[i].schematicPosition)
                }
            case let .junction(id):
                if let i = d.junctions.firstIndex(where: { $0.id == id }) { d.junctions[i].position = moved(d.junctions[i].position) }
            case let .port(id):
                if let i = d.ports.firstIndex(where: { $0.id == id }) { d.ports[i].position = moved(d.ports[i].position) }
            case let .sheet(id):
                if let i = d.sheets.firstIndex(where: { $0.id == id }) {
                    let old = d.sheets[i].position, new = moved(old)
                    d.sheets[i].position = new
                    for j in d.sheetEntries.indices where d.sheetEntries[j].childSheetID == id {
                        d.sheetEntries[j].position.x += new.x - old.x
                        d.sheetEntries[j].position.y += new.y - old.y
                    }
                }
            case let .textNote(id):
                if let i = d.textNotes.firstIndex(where: { $0.id == id }) {
                    d.textNotes[i].position = moved(d.textNotes[i].position)
                }
            default: break
            }
        }
        // Preserve existing bends and add orthogonal elbows at moved endpoints for
        // wires that already carry waypoints. Automatic wires stay automatic so they
        // are re-routed around symbols at their new positions.
        let routed = ECADCanvasGeometry.routedPaths(in: d)
        for i in d.wires.indices where !d.wires[i].points.isEmpty {
            if let path = routed[d.wires[i].id], path.count >= 2 {
                d.wires[i].points = Array(path.dropFirst().dropLast())
            }
        }
        preview = d; needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let editor else { return }
        if let start = marqueeStart, let current = marqueeCurrent {
            let screenStart = screen(start), screenEnd = screen(current)
            let bigEnough = abs(screenStart.x - screenEnd.x) > 3 || abs(screenStart.y - screenEnd.y) > 3
            if bigEnough {
                let rect = ECADRect(minX: min(start.x, current.x), maxX: max(start.x, current.x),
                                    minY: min(start.y, current.y), maxY: max(start.y, current.y))
                let found = marqueeItems(in: rect)
                let combined = marqueeAdditive ? marqueeBase.union(found) : found
                var primary: SchematicSelection? = editor.selection
                if let current = primary, !combined.contains(current) { primary = nil }
                if primary == nil {
                    // Prefer a component as the primary selection when available.
                    primary = combined.first(where: { if case .component = $0 { return true }; return false }) ?? combined.first
                }
                applySelection(combined, primary: primary)
                editor.status = combined.isEmpty ? "Ready" : "\(combined.count) item\(combined.count == 1 ? "" : "s") selected"
            } else if !marqueeAdditive {
                selectOnly(nil)
            }
        }
        if let d = preview { edit { $0 = d } }
        preview = nil; dragItems = []; dragOrigin = nil; dragOriginal = nil
        marqueeStart = nil; marqueeCurrent = nil; marqueeBase = []
        panOrigin = nil; panCenter = nil
        needsDisplay = true
    }

    // MARK: Scroll, keys, commands

    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) {
            zoom(exp(Double(event.scrollingDeltaY) * 0.015), at: p)
        } else {
            center.x -= Double(event.scrollingDeltaX) / scale
            center.y -= Double(event.scrollingDeltaY) / scale
            persistCamera(); needsDisplay = true
        }
    }
    override func magnify(with event: NSEvent) { zoom(1 + Double(event.magnification), at: convert(event.locationInWindow, from: nil)) }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let editor, let store else {
            return super.performKeyEquivalent(with: event)
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch key {
        case "d":
            duplicateSelection(); return true
        case "z":
            do {
                if event.modifierFlags.contains(.shift) { try store.redo() } else { try store.undo() }
                selectOnly(nil)
                setStatus(event.modifierFlags.contains(.shift) ? "Redo" : "Undo")
            } catch { setStatus(error.localizedDescription) }
            return true
        case "a":
            selectAllOnSheet(); return true
        case "0":
            editor.requestFit(); return true
        case "=", "+":
            editor.requestZoomIn(); return true
        case "-":
            editor.requestZoomOut(); return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    private func selectAllOnSheet() {
        guard let editor, let store else { return }
        let d = store.document
        var items = Set<SchematicSelection>()
        for c in d.components where c.sheetID == sheet { items.insert(.component(c.id)) }
        for w in d.wires where ECADCanvasGeometry.sheet(w.from, in: d) == sheet { items.insert(.wire(w.id)) }
        for l in d.labels where l.sheetID == sheet { items.insert(.label(l.id)) }
        for p in d.ports where p.sheetID == sheet { items.insert(.port(p.id)) }
        for j in d.junctions where j.sheetID == sheet { items.insert(.junction(j.id)) }
        for note in d.textNotes where note.sheetID == sheet { items.insert(.textNote(note.id)) }
        guard !items.isEmpty else { return }
        let primary = d.components.first(where: { $0.sheetID == sheet }).map { SchematicSelection.component($0.id) } ?? items.first
        applySelection(items, primary: primary)
        editor.status = "\(items.count) items selected"
    }

    override func keyDown(with event: NSEvent) {
        guard let editor else { super.keyDown(with: event); return }
        let plain = !event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.option) && !event.modifierFlags.contains(.control)
        switch event.keyCode {
        case 49: spaceDown = true
        case 53:
            wireStart = nil; waypoints = []; busStart = nil; entryStart = nil; preview = nil
            marqueeStart = nil; marqueeCurrent = nil; dragItems = []
            editor.cancelPendingPlacement()
            setTool(.select); setStatus("Ready"); needsDisplay = true
        case 51, 117: deleteSelection()
        case 15:
            if selectedComponentIDs.isEmpty { super.keyDown(with: event) } else { rotateSelection() }
        case 1 where plain:
            editor.tool = .select; editor.cancelPendingPlacement(); needsDisplay = true
        case 13 where plain:
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .wire; editor.status = "Click a pin or wire to start."
            needsDisplay = true
        case 37 where plain:
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .label; editor.status = "Click a pin or wire to place a named net."
            needsDisplay = true
        case 38 where plain:
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .junction; editor.status = "Click to place a junction."
            needsDisplay = true
        case 5 where plain:
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .ground; editor.status = "Click to place a GND port."
            needsDisplay = true
        case 17 where plain:
            editor.pendingKind = nil; editor.pendingDefinition = nil
            editor.tool = .text; editor.status = "Click to place a text note."
            needsDisplay = true
        case 3 where plain:
            editor.requestFit()
        default: super.keyDown(with: event)
        }
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false } else { super.keyUp(with: event) }
    }

    private var selectedComponentIDs: [UUID] {
        guard let editor else { return [] }
        let ids = editor.multiSelection.compactMap { item -> UUID? in
            if case let .component(id) = item { return id }
            return nil
        }
        return ids.sorted { $0.uuidString < $1.uuidString }
    }

    private func undoRedo(redo: Bool) {
        guard let store else { return }
        do {
            if redo { try store.redo() } else { try store.undo() }
            selectOnly(nil)
            setStatus(redo ? "Redo" : "Undo")
        } catch { setStatus(error.localizedDescription) }
    }
    private func rotateSelection() {
        guard let store, let editor else { return }
        let ids = Set(selectedComponentIDs)
        guard !ids.isEmpty else { return }
        do {
            try ECADActions.rotate(ids, store: store)
            editor.status = ids.count == 1 ? "Rotated component" : "Rotated \(ids.count) components"
            needsDisplay = true
        } catch { editor.status = error.localizedDescription }
    }
    private func duplicateSelection() {
        guard let store, let editor else { return }
        let ids = selectedComponentIDs
        guard !ids.isEmpty else { return }
        do {
            let created = try ECADActions.duplicate(ids, store: store)
            guard !created.isEmpty else { return }
            let items = Set(created.map { SchematicSelection.component($0) })
            applySelection(items, primary: created.first.map { .component($0) })
            editor.status = created.count == 1 ? "Duplicated component" : "Duplicated \(created.count) components"
        } catch { editor.status = error.localizedDescription }
    }
    @objc private func rotateSelected() { rotateSelection() }
    @objc private func duplicateSelected() { duplicateSelection() }
    @objc private func deleteSelected() { deleteSelection() }
    @objc private func zoomSelection() { zoomToSelection() }
    @objc private func selectPinComponent() {
        guard let editor, case let .pin(pin) = editor.selection else { return }
        selectOnly(.component(pin.componentID))
    }
    @objc private func openSelectedSheet() {
        guard let editor, case let .sheet(id) = editor.selection else { return }
        enterSheet(id)
    }
    @objc private func deleteSelectedSheet() {
        guard let editor, case let .sheet(id) = editor.selection, id != ECADSheet.rootID, let store else { return }
        let alert = NSAlert()
        alert.messageText = "Delete this sheet and its contents?"
        alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try ECADActions.removeSheet(id, store: store)
            selectOnly(nil)
            editor.navigate(ECADSheet.rootID)
        } catch { setStatus(error.localizedDescription) }
    }

    func deleteSelection() {
        guard let editor, let store else { return }
        let items = editor.multiSelection.isEmpty ? Set(editor.selection.map { [$0] } ?? []) : editor.multiSelection
        guard !items.isEmpty else { return }
        let sheets = items.compactMap { item -> UUID? in
            if case let .sheet(id) = item { return id }
            return nil
        }
        let nonSheets = items.filter { item in
            if case .sheet = item { return false }
            return true
        }
        do {
            if !nonSheets.isEmpty { try ECADActions.delete(Set(nonSheets), store: store) }
            for sheetID in sheets {
                guard sheetID != ECADSheet.rootID else {
                    editor.status = "The root sheet cannot be deleted."
                    continue
                }
                let alert = NSAlert()
                alert.messageText = "Delete this sheet and its contents?"
                alert.addButton(withTitle: "Delete"); alert.addButton(withTitle: "Cancel")
                guard alert.runModal() == .alertFirstButtonReturn else { continue }
                try ECADActions.removeSheet(sheetID, store: store)
                if editor.sheet == sheetID { editor.navigate(ECADSheet.rootID) }
            }
            if nonSheets.isEmpty && sheets.allSatisfy({ $0 == ECADSheet.rootID }) {
                selectOnly(nil)
                return
            }
            selectOnly(nil)
            editor.status = items.count == 1 ? "Selection removed" : "\(items.count) items removed"
        } catch { editor.status = error.localizedDescription }
    }

    func zoomToSelection() {
        guard let editor, let store else { return }
        let items = editor.multiSelection.isEmpty ? Set(editor.selection.map { [$0] } ?? []) : editor.multiSelection
        guard !items.isEmpty, bounds.width > 40, bounds.height > 40 else { return }
        let d = store.document
        let routed = ECADCanvasGeometry.routedPaths(in: d)
        var points: [ECADPoint] = []
        for item in items {
            switch item {
            case let .component(id):
                guard let c = d.components.first(where: { $0.id == id }) else { continue }
                points.append(c.schematicPosition)
                points += c.symbol.pins.map { c.schematicWorld($0.position) }
                for g in c.symbol.graphics { points += graphicPoints(g).map(c.schematicWorld) }
            case let .wire(id):
                if let w = d.wires.first(where: { $0.id == id }) { points += routed[w.id] ?? [] }
            case let .junction(id):
                if let j = d.junctions.first(where: { $0.id == id }) { points.append(j.position) }
            case let .port(id):
                if let p = d.ports.first(where: { $0.id == id }) { points.append(p.position) }
            case let .label(id):
                if let l = d.labels.first(where: { $0.id == id }), let p = ECADCanvasGeometry.point(l.endpoint, in: d) { points.append(p) }
            case let .bus(id):
                if let b = d.buses.first(where: { $0.id == id }) { points += b.points }
            case let .busEntry(id):
                if let e = d.busEntries.first(where: { $0.id == id }) { points.append(e.position) }
            case let .sheet(id):
                if let s = d.sheets.first(where: { $0.id == id }), s.parentID == sheet {
                    let n = d.sheetEntries.filter { $0.childSheetID == s.id }.count
                    let h = max(8, Double(n + 1) * 2.54)
                    points += [s.position, .init(x: s.position.x + 30, y: s.position.y + h)]
                }
            case let .pin(pin):
                if let c = d.components.first(where: { $0.id == pin.componentID }),
                   let p = c.symbol.pins.first(where: { $0.pinNumber == pin.pinNumber }) {
                    points.append(c.schematicWorld(p.position))
                }
            case let .textNote(id):
                if let note = d.textNotes.first(where: { $0.id == id }) {
                    let width = Double(noteScreenRect(note).width) / scale
                    points.append(note.position)
                    points.append(.init(x: note.position.x + width, y: note.position.y + 5.5))
                }
            }
        }
        guard let first = points.first else { return }
        let minX = points.map(\.x).min() ?? first.x, maxX = points.map(\.x).max() ?? first.x
        let minY = points.map(\.y).min() ?? first.y, maxY = points.map(\.y).max() ?? first.y
        center = .init(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        let dx = max(maxX - minX, 5), dy = max(maxY - minY, 4)
        scale = min(40, max(3, min(Double(bounds.width - 120) / dx, Double(bounds.height - 120) / dy)))
        persistCamera(); needsDisplay = true
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let editor else { return nil }
        let p = eventPoint(event)
        if let hitItem = hit(p), !editor.multiSelection.contains(hitItem) {
            selectOnly(hitItem)
        }
        let items = editor.multiSelection
        guard !items.isEmpty else { return nil }
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = self; menu.addItem(i)
        }
        let componentCount = items.filter { if case .component = $0 { return true }; return false }.count
        if componentCount > 0 {
            item("Rotate 90°", #selector(rotateSelected))
            item(componentCount == 1 ? "Duplicate" : "Duplicate \(componentCount) Components", #selector(duplicateSelected))
            menu.addItem(.separator())
        }
        if items.count == 1, case let .sheet(id) = items.first! {
            item("Open Sheet", #selector(openSelectedSheet))
            if id != ECADSheet.rootID { item("Delete Sheet…", #selector(deleteSelectedSheet)) }
        } else if items.count == 1, case .pin = items.first! {
            item("Select Component", #selector(selectPinComponent))
            menu.addItem(.separator())
            item("Delete", #selector(deleteSelected))
        } else {
            item(items.count > 1 ? "Delete \(items.count) Items" : "Delete", #selector(deleteSelected))
        }
        menu.addItem(.separator())
        item("Zoom to Selection", #selector(zoomSelection))
        return menu
    }

    // MARK: Drag & drop from the component library

    private func draggedPayload(_ sender: NSDraggingInfo) -> String? {
        let pb = sender.draggingPasteboard
        let type = NSPasteboard.PasteboardType(ComponentDrag.type.identifier)
        if let s = pb.string(forType: type), !s.isEmpty { return s }
        if let data = pb.data(forType: type), let s = String(data: data, encoding: .utf8), !s.isEmpty { return s }
        if let s = pb.string(forType: .string), !s.isEmpty { return s }
        return nil
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggedPayload(sender) != nil ? .copy : []
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard draggedPayload(sender) != nil else { dropPreview = nil; return [] }
        let location = convert(sender.draggingLocation, from: nil)
        dropPreview = snapped(world(location))
        needsDisplay = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) {
        dropPreview = nil; needsDisplay = true
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        dropPreview = nil
        guard let payload = draggedPayload(sender) else { return false }
        let location = convert(sender.draggingLocation, from: nil)
        dropPayload(payload, snapped(world(location)))
        needsDisplay = true
        return true
    }
}

/// Small value-type rectangle used by marquee hit testing.
struct ECADRect {
    var minX: Double
    var maxX: Double
    var minY: Double
    var maxY: Double
}
