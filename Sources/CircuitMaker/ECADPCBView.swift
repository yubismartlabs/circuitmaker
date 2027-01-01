import AppKit
import SwiftUI
import ECADCore

struct ECADPCBView: NSViewRepresentable {
    var store: ECADProjectStore
    var session: ECADPCBSession

    func makeNSView(context: Context) -> PCBLayoutCanvas {
        let v = PCBLayoutCanvas()
        v.store = store
        v.session = session
        session.redraw = { [weak v] in v?.needsDisplay = true }
        v.fitRequest = session.fitRequest
        v.focusRequest = session.focusRequest
        v.zoomRequest = session.zoomRequest
        v.zoomToSelectionRequest = session.zoomToSelectionRequest
        return v
    }

    func updateNSView(_ v: PCBLayoutCanvas, context: Context) {
        v.store = store
        v.session = session
        if v.fitRequest != session.fitRequest { v.fitRequest = session.fitRequest; v.fitBoard() }
        if v.focusRequest != session.focusRequest {
            v.focusRequest = session.focusRequest
            if let p = session.focusPoint { v.focus(on: p) }
        }
        if v.zoomRequest != session.zoomRequest {
            let delta = session.zoomRequest - v.zoomRequest
            v.zoomRequest = session.zoomRequest
            v.zoomAt(pow(1.25, Double(delta)), at: CGPoint(x: v.bounds.midX, y: v.bounds.midY))
        }
        if v.zoomToSelectionRequest != session.zoomToSelectionRequest {
            v.zoomToSelectionRequest = session.zoomToSelectionRequest
            v.zoomToSelection()
        }
        v.needsDisplay = true
    }
}

@MainActor final class PCBLayoutCanvas: NSView {
    var store: ECADProjectStore?
    var session: ECADPCBSession?
    var center = ECADPoint(x: 40, y: 30)
    private(set) var scale = 8.0
    var fitRequest = -1, focusRequest = 0, zoomRequest = 0, zoomToSelectionRequest = 0
    private var initialFit = false
    private var panStart: NSPoint?
    private var panCenter: ECADPoint?
    private var spaceDown = false
    private var tracking: NSTrackingArea?
    private var dragStart: ECADPoint?
    private var dragOrigins: [UUID: PCBPlacement] = [:]
    private var dragPreview: [UUID: PCBPlacement]?
    private var marqueeStart: ECADPoint?
    private var marqueeCurrent: ECADPoint?
    private var marqueeBase: Set<ECADPCBSelection> = []
    private var cachedDoc: ECADDocument?
    private var netByPin: [PinReference: String] = [:]
    private var didInitialLayout = false

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var doc: ECADDocument { session?.draft?.document ?? store?.document ?? .init() }
    private var snapStep: Double { session?.gridStep ?? 0.25 }
    private var snapOn: Bool { session?.snapEnabled ?? true }

    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        layer.masksToBounds = true
        return layer
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        psClipBackingLayerToBounds()
    }

    // MARK: Camera

    override func layout() {
        super.layout()
        psClipBackingLayerToBounds()
        guard !initialFit, bounds.width > 50, bounds.height > 50 else { return }
        initialFit = true
        if let c = session?.camera.center, let s = session?.camera.scale {
            center = c
            scale = min(60, max(1, s))
        } else {
            fitBoard()
        }
    }

    private func saveCamera() {
        session?.camera.center = center
        session?.camera.scale = scale
    }

    func fitBoard() {
        guard bounds.width > 50, bounds.height > 50 else { return }
        let box = ECADBox(doc.board.outline)
        center = .init(x: (box.minX + box.maxX) / 2, y: (box.minY + box.maxY) / 2)
        scale = min(30, max(1, min(Double(bounds.width - 70) / max(1, box.maxX - box.minX),
                                   Double(bounds.height - 70) / max(1, box.maxY - box.minY))))
        saveCamera()
        needsDisplay = true
    }

    func focus(on p: ECADPoint) {
        center = p
        saveCamera()
        needsDisplay = true
    }

    func zoomToSelection() {
        guard let s = session, bounds.width > 50, bounds.height > 50 else { return }
        let d = doc
        var points: [ECADPoint] = []
        for item in s.effectiveSelection {
            switch item {
            case let .component(id):
                if let c = d.components.first(where: { $0.id == id }), let p = d.placements[id] {
                    points += ECADPCBGeometry.componentBounds(c, placement: p)
                }
            case let .pin(pin):
                if let pad = ECADPCBGeometry.pads(d).first(where: { $0.pin == pin }) { points.append(pad.center) }
            case let .trace(id):
                if let t = d.traces.first(where: { $0.id == id }) { points += t.points }
            case let .via(id):
                if let v = d.vias.first(where: { $0.id == id }) {
                    let r = v.diameter / 2
                    points += [.init(x: v.position.x - r, y: v.position.y - r), .init(x: v.position.x + r, y: v.position.y + r)]
                }
            case let .pour(id):
                if let p = d.pours.first(where: { $0.id == id }) { points += p.boundary }
            case let .keepout(id):
                if let k = d.keepouts.first(where: { $0.id == id }) { points += k.boundary }
            case let .dimension(id):
                if let dim = d.dimensions.first(where: { $0.id == id }) { points += [dim.start, dim.end] }
            }
        }
        guard !points.isEmpty else { s.status = "Select something to zoom to."; return }
        let minX = points.map(\.x).min() ?? 0, maxX = points.map(\.x).max() ?? 0
        let minY = points.map(\.y).min() ?? 0, maxY = points.map(\.y).max() ?? 0
        let w = max(0.5, maxX - minX), h = max(0.5, maxY - minY)
        center = .init(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
        scale = min(60, max(1.2, min(Double(bounds.width - 90) / w, Double(bounds.height - 90) / h)))
        saveCamera()
        s.status = "Zoomed to selection"
        needsDisplay = true
    }

    private func screen(_ p: ECADPoint) -> CGPoint {
        CGPoint(x: bounds.midX + (p.x - center.x) * scale, y: bounds.midY + (p.y - center.y) * scale)
    }
    private func world(_ p: NSPoint) -> ECADPoint {
        .init(x: center.x + Double(p.x - bounds.midX) / scale, y: center.y + Double(p.y - bounds.midY) / scale)
    }
    private func eventPoint(_ e: NSEvent) -> ECADPoint { world(convert(e.locationInWindow, from: nil)) }
    private func snapped(_ p: ECADPoint) -> ECADPoint {
        guard snapOn, snapStep > 0 else { return p }
        return ECADCanvasGeometry.snap(p, step: snapStep)
    }

    func zoomAt(_ factor: Double, at p: CGPoint) {
        let a = world(p)
        scale = min(60, max(1, scale * factor))
        let b = world(p)
        center.x += a.x - b.x
        center.y += a.y - b.y
        saveCamera()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(t); tracking = t; super.updateTrackingAreas()
    }

    // MARK: Drawing helpers

    private func path(_ points: [ECADPoint], closed: Bool = false) -> NSBezierPath {
        let b = NSBezierPath()
        if let first = points.first {
            b.move(to: screen(first)); for p in points.dropFirst() { b.line(to: screen(p)) }
            if closed { b.close() }
        }
        return b
    }
    private func stroke(_ points: [ECADPoint], color: NSColor, width: CGFloat = 1,
                        closed: Bool = false, dash: [CGFloat]? = nil) {
        let p = path(points, closed: closed); p.lineWidth = width
        p.lineJoinStyle = .round; p.lineCapStyle = .round
        if let dash { p.setLineDash(dash, count: dash.count, phase: 0) }
        color.setStroke(); p.stroke()
    }
    private func fill(_ points: [ECADPoint], color: NSColor) {
        color.setFill(); path(points, closed: true).fill()
    }
    private func circle(_ p: ECADPoint, radius: Double, color: NSColor) {
        let q = screen(p), r = radius * scale
        color.setFill(); NSBezierPath(ovalIn: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)).fill()
    }
    private func text(_ s: String, at p: ECADPoint, color: NSColor) {
        (s as NSString).draw(at: screen(p), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .medium), .foregroundColor: color])
    }
    private func drawDimension(_ dim: ECADDimension, selected: Bool, preview: Bool) {
        let a = screen(dim.start), b = screen(dim.end)
        let color: NSColor = selected || preview ? .systemYellow : .systemTeal
        let p = NSBezierPath(); p.move(to: a); p.line(to: b); p.lineWidth = selected || preview ? 1.8 : 1.2
        if preview { p.setLineDash([4, 3], count: 2, phase: 0) }
        color.setStroke(); p.stroke()
        let dx = b.x - a.x, dy = b.y - a.y, len = max(1, hypot(dx, dy))
        let nx = -dy / len, ny = dx / len
        for q in [a, b] {
            let tick = NSBezierPath()
            tick.move(to: CGPoint(x: q.x + nx * 5, y: q.y + ny * 5))
            tick.line(to: CGPoint(x: q.x - nx * 5, y: q.y - ny * 5))
            tick.lineWidth = 1.2; color.setStroke(); tick.stroke()
        }
        let label = String(format: "%.2f mm", dim.length)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .semibold), .foregroundColor: color]
        let size = (label as NSString).size(withAttributes: attrs)
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        (label as NSString).draw(at: CGPoint(x: mid.x - size.width / 2 + nx * 10, y: mid.y - size.height / 2 + ny * 10), withAttributes: attrs)
    }
    private func segmentDistance(_ p: ECADPoint, _ a: ECADPoint, _ b: ECADPoint) -> Double {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0.000000001 else { return ECADGeometry.distance(p, a) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return ECADGeometry.distance(p, .init(x: a.x + t * dx, y: a.y + t * dy))
    }
    private func boundaryDistance(_ p: ECADPoint, _ boundary: [ECADPoint]) -> Double {
        guard boundary.count >= 2 else { return .infinity }
        var best = Double.infinity
        for i in 0..<boundary.count {
            let a = boundary[i], b = boundary[(i + 1) % boundary.count]
            best = min(best, segmentDistance(p, a, b))
        }
        return best
    }
    private func copper(_ layer: PCBLayer) -> NSColor {
        switch layer {
        case .topCopper: return .systemRed
        case .bottomCopper: return .systemBlue
        case .innerCopper1: return .systemGreen
        case .innerCopper2: return .systemPurple
        default: return .systemGray
        }
    }
    private func opacity(_ layer: PCBLayer) -> CGFloat {
        guard let s = session else { return 1 }
        return s.singleLayer && layer != s.layer ? 0.13 : 1
    }
    private func isSelected(_ item: ECADPCBSelection) -> Bool {
        session?.effectiveSelection.contains(item) ?? false
    }
    private func graphic(_ g: ECADGraphic, placement: PCBPlacement, color: NSColor) {
        func w(_ p: ECADPoint) -> ECADPoint { placement.world(p) }
        switch g {
        case let .line(a, b): stroke([w(a), w(b)], color: color)
        case let .rectangle(a, b): stroke([w(a), w(.init(x: b.x, y: a.y)), w(b), w(.init(x: a.x, y: b.y))], color: color, closed: true)
        case let .ellipse(a, b):
            let points = (0..<48).map { i -> ECADPoint in
                let t = Double(i) * 2 * .pi / 48
                return w(.init(x: (a.x + b.x) / 2 + abs(a.x - b.x) / 2 * cos(t), y: (a.y + b.y) / 2 + abs(a.y - b.y) / 2 * sin(t)))
            }
            stroke(points, color: color, closed: true)
        case let .arc(a, b, c): stroke([w(a), w(b), w(c)], color: color)
        case let .polyline(p): stroke(p.map(w), color: color)
        case let .text(t, p): text(t, at: w(p), color: color)
        }
    }

    private func drawGrid() {
        guard let s = session, s.gridVisible, s.gridStep > 0 else { return }
        var step = s.gridStep
        while step * scale < 9 { step *= 2 }
        let low = world(NSPoint(x: 0, y: 0)), high = world(NSPoint(x: bounds.maxX, y: bounds.maxY))
        let startX = floor(low.x / step) * step, startY = floor(low.y / step) * step
        let cols = Int((high.x - startX) / step), rows = Int((high.y - startY) / step)
        guard cols >= 0, rows >= 0, cols < 600, rows < 600 else { return }
        let dots = NSBezierPath()
        for i in 0...cols {
            let x = screen(.init(x: startX + Double(i) * step, y: 0)).x
            for j in 0...rows {
                let y = screen(.init(x: 0, y: startY + Double(j) * step)).y
                dots.appendRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
            }
        }
        PSColor.gridDot.setFill(); dots.fill()
        // Origin axes anchor the board in world coordinates.
        let origin = screen(.init(x: 0, y: 0))
        let axes = NSBezierPath()
        axes.move(to: .init(x: origin.x, y: 0)); axes.line(to: .init(x: origin.x, y: bounds.maxY))
        axes.move(to: .init(x: 0, y: origin.y)); axes.line(to: .init(x: bounds.maxX, y: origin.y))
        axes.lineWidth = 1
        PSColor.gridMajor.setStroke(); axes.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        PSColor.boardCanvas.setFill(); dirtyRect.fill()
        drawGrid()
        guard let session, let store else { return }
        var d = doc
        if let preview = dragPreview { for (id, p) in preview { d.placements[id] = p } }
        if cachedDoc != store.document {
            cachedDoc = store.document; netByPin = [:]
            for net in store.nets.values { for pin in net.pins { netByPin[pin] = net.name } }
        }
        let highlighted: String?
        switch store.probe?.target {
        case let .net(n): highlighted = n
        case let .pin(p): highlighted = netByPin[p]
        default: highlighted = nil
        }
        let outline = path(d.board.outline, closed: true)
        NSColor.ps(light: NSColor(psHex: 0x16463A), dark: NSColor(psHex: 0x0C261E)).setFill(); outline.fill()
        NSGraphicsContext.saveGraphicsState(); outline.addClip()
        for pour in d.pours where session.visible.contains(pour.layer) {
            let color = copper(pour.layer).withAlphaComponent(0.28 * opacity(pour.layer))
            color.setFill()
            for span in session.fills[pour.id] ?? [] {
                let a = screen(.init(x: span.x, y: span.y)), b = screen(.init(x: span.x + span.width, y: span.y + span.height))
                NSBezierPath(rect: CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)).fill()
            }
            if isSelected(.pour(pour.id)) { stroke(pour.boundary, color: .systemYellow, width: 2, closed: true) }
        }
        // Draw inactive copper first, active copper last.
        let layers = d.board.copperLayers.filter { $0 != session.layer } + [session.layer]
        for layer in layers where session.visible.contains(layer) {
            let col = copper(layer).withAlphaComponent(opacity(layer))
            for t in d.traces where t.layer == layer {
                let chosen = isSelected(.trace(t.id)) || (highlighted != nil && netByPin[t.anchor] == highlighted)
                stroke(t.points, color: chosen ? .systemYellow : col, width: max(1, t.width * scale))
            }
        }
        for pad in ECADPCBGeometry.pads(d) {
            let poly = ECADGeometry.padPolygon(pad.pad, placement: pad.placement)
            let selected = pad.pin.map { isSelected(.pin($0)) || isSelected(.component(pad.component)) || (highlighted != nil && netByPin[$0] == highlighted) } ?? false
            let layer: PCBLayer = pad.placement.bottom ? .bottomCopper : .topCopper
            if session.visible.contains(layer) || (pad.pad.drillDiameter ?? 0) > 0 {
                fill(poly, color: selected ? .systemYellow : NSColor.systemYellow.withAlphaComponent(opacity(layer)))
                if session.visible.contains(pad.placement.bottom ? .bottomSoldermask : .topSoldermask) {
                    stroke(poly, color: .systemGreen.withAlphaComponent(0.65 * opacity(layer)), width: 0.8, closed: true)
                }
            }
            if let drill = pad.pad.drillDiameter { circle(pad.center, radius: drill / 2, color: .black) }
        }
        for via in d.vias {
            let selected = isSelected(.via(via.id)) || (highlighted != nil && netByPin[via.anchor] == highlighted)
            circle(via.position, radius: via.diameter / 2, color: selected ? .systemYellow : .systemOrange)
            circle(via.position, radius: via.drill / 2, color: .black)
        }
        NSGraphicsContext.restoreGraphicsState()
        if session.visible.contains(.boardOutline) {
            stroke(d.board.outline, color: .white.withAlphaComponent(0.85), width: 2, closed: true)
        }
        for c in d.components {
            guard let placement = d.placements[c.id] else { continue }
            let selected = isSelected(.component(c.id)) || (store.probe?.componentIDs.contains(c.id) ?? false)
            if session.visible.contains(.fabrication) {
                for g in c.footprint.fabrication { graphic(g, placement: placement, color: .systemTeal.withAlphaComponent(0.8)) }
            }
            for hole in c.footprint.holes {
                circle(placement.world(hole.position), radius: hole.diameter / 2, color: .black)
            }
            let silkLayer: PCBLayer = placement.bottom ? .bottomSilkscreen : .topSilkscreen
            if session.visible.contains(silkLayer) {
                for g in c.footprint.silkscreen { graphic(g, placement: placement, color: .white.withAlphaComponent(opacity(silkLayer))) }
                text(c.designator, at: placement.world(.init(x: 0, y: -2)), color: .white)
            }
            if selected || session.visible.contains(.courtyard) {
                stroke(ECADPCBGeometry.componentBounds(c, placement: placement),
                       color: selected ? .systemYellow : .systemCyan.withAlphaComponent(0.45),
                       width: selected ? 2 : 1, closed: true, dash: selected ? nil : [4, 3])
            }
        }
        if session.showRats {
            for air in store.snapshot.airwires {
                if let a = air.start, let b = air.end {
                    let chosen = highlighted != nil && netByPin[air.from] == highlighted
                    stroke([a, b], color: chosen ? .systemYellow : .systemCyan.withAlphaComponent(0.7), width: 1, dash: [4, 3])
                }
            }
        }
        for keepout in d.keepouts where session.visible.contains(keepout.layer) {
            let selected = isSelected(.keepout(keepout.id))
            let color = copper(keepout.layer)
            fill(keepout.boundary, color: color.withAlphaComponent(0.10))
            stroke(keepout.boundary, color: selected ? .systemYellow : color.withAlphaComponent(0.9), width: selected ? 2.5 : 1.5,
                   closed: true, dash: [5, 3])
            if let first = keepout.boundary.first {
                text("KEEPOUT · " + PCBLayerNaming.name(keepout.layer), at: .init(x: first.x + 0.4, y: first.y + 0.4),
                     color: selected ? .systemYellow : color)
            }
        }
        for dimension in d.dimensions {
            drawDimension(dimension, selected: isSelected(.dimension(dimension.id)), preview: false)
        }
        if session.tool == .dimension, let start = session.dimensionStart, let pointer = session.pointer {
            drawDimension(ECADDimension(start: start, end: pointer), selected: true, preview: true)
        }
        for issue in session.issues {
            if let p = issue.position {
                circle(p, radius: max(0.18, 3 / scale), color: issue.severity == .error ? .systemRed : .systemOrange)
            }
        }
        if let draft = session.draft, let pointer = session.pointer {
            let preview = session.preview
            let points = preview?.points ?? ECADRouter.corner(from: draft.start, to: pointer, style: session.corner)
            stroke(points, color: preview?.valid == false ? .systemRed : .systemYellow, width: max(2, session.width * scale))
            if let preview { for t in preview.replacements { stroke(t.points, color: .systemOrange, width: max(2, t.width * scale), dash: [5, 3]) } }
        }
        if !session.vertices.isEmpty {
            var p = session.vertices
            if let pointer = session.pointer { p.append(pointer) }
            let previewColor: NSColor = session.tool == .pour ? .systemOrange : (session.tool == .keepout ? .systemTeal : .white)
            stroke(p, color: previewColor, width: 2, dash: [5, 3])
        }
        if session.tool == .place, let id = session.placing, let p = session.pointer,
           let c = d.components.first(where: { $0.id == id }) {
            stroke(ECADPCBGeometry.componentBounds(c, placement: .init(position: p)), color: .systemYellow, width: 2, closed: true)
        }
        if let a = marqueeStart, let b = marqueeCurrent {
            let sa = screen(a), sb = screen(b)
            let r = CGRect(x: min(sa.x, sb.x), y: min(sa.y, sb.y), width: abs(sb.x - sa.x), height: abs(sb.y - sa.y))
            let box = NSBezierPath(rect: r)
            NSColor.controlAccentColor.withAlphaComponent(0.10).setFill(); box.fill()
            box.lineWidth = 1; NSColor.controlAccentColor.setStroke(); box.stroke()
        }
        if let p = session.pointer, session.tool != .select, session.draft == nil {
            let q = screen(p), cross = NSBezierPath()
            cross.move(to: .init(x: q.x - 8, y: q.y)); cross.line(to: .init(x: q.x + 8, y: q.y))
            cross.move(to: .init(x: q.x, y: q.y - 8)); cross.line(to: .init(x: q.x, y: q.y + 8))
            NSColor.secondaryLabelColor.setStroke(); cross.stroke()
        }
    }

    // MARK: Hit testing

    private func select(at p: ECADPoint) -> ECADPCBSelection? {
        guard let session else { return nil }
        let tol = 6 / scale, d = doc
        for dimension in d.dimensions.reversed() where segmentDistance(p, dimension.start, dimension.end) <= tol {
            return .dimension(dimension.id)
        }
        for keepout in d.keepouts where keepout.layer == session.layer && boundaryDistance(p, keepout.boundary) <= tol {
            return .keepout(keepout.id)
        }
        if let pad = ECADPCBGeometry.pad(at: p, in: d, tolerance: tol), let pin = pad.pin { return .pin(pin) }
        if let via = d.vias.first(where: { ECADGeometry.distance(p, $0.position) <= $0.diameter / 2 + tol }) { return .via(via.id) }
        if let id = ECADPCBGeometry.trace(at: p, in: d, tolerance: tol, layer: session.layer) { return .trace(id) }
        if let id = ECADPCBGeometry.component(at: p, in: d) { return .component(id) }
        for keepout in d.keepouts.reversed() where keepout.layer == session.layer && ECADGeometry.inside(p, keepout.boundary) {
            return .keepout(keepout.id)
        }
        if let pour = d.pours.first(where: { ECADGeometry.inside(p, $0.boundary) && $0.layer == session.layer }) { return .pour(pour.id) }
        return nil
    }
    private func via(at p: ECADPoint, in d: ECADDocument) -> ECADVia? {
        d.vias.filter { ECADGeometry.distance(p, $0.position) <= $0.diameter / 2 + 5 / scale }
            .min { ECADGeometry.distance(p, $0.position) < ECADGeometry.distance(p, $1.position) }
    }

    // MARK: Marquee

    private struct WorldRect {
        var minX: Double, maxX: Double, minY: Double, maxY: Double
        init(_ a: ECADPoint, _ b: ECADPoint) {
            minX = min(a.x, b.x); maxX = max(a.x, b.x); minY = min(a.y, b.y); maxY = max(a.y, b.y)
        }
        func contains(_ p: ECADPoint) -> Bool { p.x >= minX && p.x <= maxX && p.y >= minY && p.y <= maxY }
        func intersects(_ points: [ECADPoint]) -> Bool {
            guard let first = points.first else { return false }
            var lo = first, hi = first
            for p in points.dropFirst() { lo.x = min(lo.x, p.x); lo.y = min(lo.y, p.y); hi.x = max(hi.x, p.x); hi.y = max(hi.y, p.y) }
            return !(hi.x < minX || lo.x > maxX || hi.y < minY || lo.y > maxY)
        }
        func intersectsSegment(_ a: ECADPoint, _ b: ECADPoint) -> Bool {
            if contains(a) || contains(b) { return true }
            if max(a.x, b.x) < minX || min(a.x, b.x) > maxX || max(a.y, b.y) < minY || min(a.y, b.y) > maxY { return false }
            func cross(_ o: ECADPoint, _ p: ECADPoint, _ q: ECADPoint) -> Double {
                (p.x - o.x) * (q.y - o.y) - (p.y - o.y) * (q.x - o.x)
            }
            let corners = [ECADPoint(x: minX, y: minY), .init(x: maxX, y: minY), .init(x: maxX, y: maxY), .init(x: minX, y: maxY)]
            for i in 0..<4 {
                let c = corners[i], d = corners[(i + 1) % 4]
                let d1 = cross(a, b, c), d2 = cross(a, b, d), d3 = cross(c, d, a), d4 = cross(c, d, b)
                if ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0)) { return true }
            }
            return false
        }
    }

    private func marqueeItems(_ rect: WorldRect) -> Set<ECADPCBSelection> {
        let d = doc
        var items: Set<ECADPCBSelection> = []
        for c in d.components {
            guard let p = d.placements[c.id] else { continue }
            if rect.intersects(ECADPCBGeometry.componentBounds(c, placement: p)) { items.insert(.component(c.id)) }
        }
        for t in d.traces {
            let pts = t.points
            if pts.count == 1 {
                if rect.contains(pts[0]) { items.insert(.trace(t.id)) }
                continue
            }
            for i in 0..<max(0, pts.count - 1) where rect.intersectsSegment(pts[i], pts[i + 1]) {
                items.insert(.trace(t.id)); break
            }
        }
        for v in d.vias where rect.contains(v.position) { items.insert(.via(v.id)) }
        for p in d.pours where rect.intersects(p.boundary) { items.insert(.pour(p.id)) }
        for k in d.keepouts where rect.intersects(k.boundary) { items.insert(.keepout(k.id)) }
        for dim in d.dimensions where rect.intersectsSegment(dim.start, dim.end) { items.insert(.dimension(dim.id)) }
        return items
    }

    private func applyMarquee(_ world: ECADPoint, store: ECADProjectStore) {
        guard let s = session, let start = marqueeStart else { return }
        marqueeCurrent = world
        let items = marqueeBase.union(marqueeItems(WorldRect(start, world)))
        let primary: ECADPCBSelection? = items.first { if case .component = $0 { return true }; return false } ?? items.first
        s.setSelection(items, primary: primary, store: store)
        needsDisplay = true
    }

    // MARK: Mouse + keyboard

    override func mouseMoved(with event: NSEvent) {
        guard let s = session, let store else { return }
        let raw = eventPoint(event)
        let hit = s.draft == nil ? nil : ECADPCBGeometry.pad(at: raw, in: doc, tolerance: 5 / scale, layer: s.layer)
        let p = hit?.center ?? via(at: raw, in: doc)?.position ?? snapped(raw)
        if s.pointer != p {
            s.pointer = p
            if s.draft != nil { s.preview = nil; s.requestPreview(p, store: store) }
            needsDisplay = true
        }
    }
    override func mouseExited(with event: NSEvent) { session?.pointer = nil; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        guard let s = session, let store else { return }
        window?.makeFirstResponder(self)
        if spaceDown || event.modifierFlags.contains(.option) { beginPan(event); return }
        let raw = eventPoint(event), p = snapped(raw), d = doc
        s.pointer = p
        let additive = event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.command)
        switch s.tool {
        case .select:
            let hit = select(at: raw)
            if let hit {
                if additive {
                    s.toggleSelection(hit, store: store)
                } else if !s.effectiveSelection.contains(hit) {
                    s.setSelection([hit], primary: hit, store: store)
                } else {
                    s.setSelection(s.effectiveSelection, primary: hit, store: store)
                }
                let componentID = hit.componentID
                if let componentID, let placement = d.placements[componentID] {
                    let selectedIDs = Set(s.effectiveSelection.compactMap(\.componentID))
                    var ids: Set<UUID> = [componentID]
                    if selectedIDs.contains(componentID), !additive { ids = selectedIDs }
                    dragStart = raw
                    dragOrigins = [:]
                    for id in ids { if let pl = d.placements[id] { dragOrigins[id] = pl } }
                    _ = placement
                    dragPreview = nil
                }
            } else {
                marqueeBase = additive ? s.effectiveSelection : []
                marqueeStart = raw
                marqueeCurrent = raw
                if !additive { s.setSelection([], primary: nil, store: store) }
            }
        case .place:
            if let id = s.placing {
                s.move(id, placement: .init(position: p), store: store)
                s.select(.component(id), store: store); s.cancelRoute()
            }
        case .route:
            let hit = ECADPCBGeometry.pad(at: raw, in: d, tolerance: 5 / scale, layer: s.draft == nil ? nil : s.layer)
            if s.draft == nil {
                if let hit, let pin = hit.pin {
                    let layer: PCBLayer = (hit.pad.drillDiameter ?? 0) > 0 ? s.layer : (hit.placement.bottom ? .bottomCopper : .topCopper)
                    s.startRoute(pin, point: hit.center, layer: layer, store: store)
                } else if let v = via(at: raw, in: d) {
                    s.startRoute(v.anchor, point: v.position, layer: s.layer, store: store)
                } else { s.status = "Click a pad or via to start." }
            } else if let hit, let pin = hit.pin, pin != s.draft?.anchor {
                s.addSegment(to: hit.center, finish: pin, store: store)
            } else if let v = via(at: raw, in: d) {
                s.addSegment(to: v.position, finish: v.anchor, store: store)
            } else {
                s.addSegment(to: p, store: store)
            }
        case .pour, .outline, .keepout:
            if event.clickCount >= 2 {
                if let last = s.vertices.last, ECADGeometry.distance(last, p) > 0.001 { s.vertices.append(p) }
                finishPolygon()
            } else { s.vertices.append(p) }
        case .via:
            guard s.viaDiameter > s.viaDrill, s.viaDrill > 0 else {
                s.status = "Set a via diameter larger than its drill."; break
            }
            let layers = [s.layer] + d.board.copperLayers.filter { $0 != s.layer }
            let tolerance = 8 / scale
            guard let traceID = layers.lazy.compactMap({ ECADPCBGeometry.trace(at: raw, in: d, tolerance: tolerance, layer: $0) }).first,
                  let trace = d.traces.first(where: { $0.id == traceID }) else {
                s.status = "Click a copper trace to place a via on it."; break
            }
            let candidate = ECADVia(anchor: trace.anchor, position: p, diameter: s.viaDiameter, drill: s.viaDrill)
            guard ECADRouter.viaIsClear(candidate, snapshot: store.snapshot, document: d) else {
                s.status = "Via violates clearance or hole spacing."; break
            }
            do {
                try store.update { $0.vias.append(candidate) }
                s.setSelection([.via(candidate.id)], primary: .via(candidate.id), store: store)
                s.status = "Via placed on \(PCBLayerNaming.name(trace.layer))"
            } catch { s.status = error.localizedDescription }
        case .dimension:
            if let start = s.dimensionStart {
                let candidate = ECADDimension(start: start, end: p)
                guard candidate.length > 0.000001 else { s.status = "Dimension needs two distinct points."; break }
                do {
                    try store.update { $0.dimensions.append(candidate) }
                    s.dimensionStart = nil
                    s.setSelection([.dimension(candidate.id)], primary: .dimension(candidate.id), store: store)
                    s.status = String(format: "Dimension %.2f mm", candidate.length)
                } catch { s.status = error.localizedDescription }
            } else {
                s.dimensionStart = p
                s.status = "Click the end point of the dimension."
            }
        }
        needsDisplay = true
    }

    private func finishPolygon() {
        guard let s = session, let store else { return }
        let points = s.vertices
        guard ECADGeometry.validPolygon(points) else { s.status = "Draw a non-intersecting polygon with at least three vertices."; return }
        do {
            if s.tool == .outline {
                try store.update { $0.board.outline = points }
            } else if s.tool == .keepout {
                try store.update { $0.keepouts.append(ECADKeepout(layer: s.layer, boundary: points)) }
            } else if let anchor = s.pourAnchor {
                try store.update { $0.pours.append(.init(anchor: anchor, layer: s.layer, boundary: points,
                                                        clearance: s.pourClearance, thermalRelief: s.thermal)) }
            } else { s.status = "Choose a net for the pour."; return }
            s.cancelRoute(); s.status = "Polygon committed"
        } catch { s.status = error.localizedDescription }
    }

    override func mouseDragged(with event: NSEvent) {
        if panStart != nil { pan(event); return }
        guard let s = session, let store else { return }
        let raw = eventPoint(event)
        if marqueeStart != nil {
            applyMarquee(raw, store: store)
            return
        }
        guard let start = dragStart, !dragOrigins.isEmpty else { return }
        let snappedDelta = snapped(.init(x: raw.x - start.x, y: raw.y - start.y))
        var previews: [UUID: PCBPlacement] = [:]
        for (id, base) in dragOrigins {
            var p = base
            p.position = .init(x: base.position.x + snappedDelta.x, y: base.position.y + snappedDelta.y)
            previews[id] = p
        }
        dragPreview = previews
        if dragOrigins.count == 1, let (id, p) = previews.first {
            s.setSelection([.component(id)], primary: .component(id), store: store)
            s.pointer = p.position
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        if marqueeStart != nil {
            marqueeStart = nil; marqueeCurrent = nil; marqueeBase = []
            needsDisplay = true
            return
        }
        if let preview = dragPreview, !preview.isEmpty, let s = session, let store {
            s.moveMany(preview, store: store)
        }
        dragStart = nil; dragOrigins = [:]; dragPreview = nil
        panStart = nil; panCenter = nil
        needsDisplay = true
    }

    private func beginPan(_ e: NSEvent) { panStart = convert(e.locationInWindow, from: nil); panCenter = center }
    private func pan(_ e: NSEvent) {
        guard let a = panStart, let b = panCenter else { return }
        let p = convert(e.locationInWindow, from: nil)
        center = .init(x: b.x - Double(p.x - a.x) / scale, y: b.y - Double(p.y - a.y) / scale)
        needsDisplay = true
    }
    override func otherMouseDown(with event: NSEvent) { beginPan(event) }
    override func otherMouseDragged(with event: NSEvent) { pan(event) }
    override func otherMouseUp(with event: NSEvent) { panStart = nil; panCenter = nil; saveCamera() }
    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command) { zoomAt(exp(Double(event.scrollingDeltaY) * 0.015), at: p) }
        else {
            center.x -= Double(event.scrollingDeltaX) / scale
            center.y -= Double(event.scrollingDeltaY) / scale
            saveCamera()
            needsDisplay = true
        }
    }
    override func magnify(with event: NSEvent) { zoomAt(1 + Double(event.magnification), at: convert(event.locationInWindow, from: nil)) }

    private func selectAll(_ store: ECADProjectStore) {
        guard let s = session else { return }
        let d = doc
        var items: Set<ECADPCBSelection> = []
        for c in d.components where d.placements[c.id] != nil { items.insert(.component(c.id)) }
        for t in d.traces { items.insert(.trace(t.id)) }
        for v in d.vias { items.insert(.via(v.id)) }
        for p in d.pours { items.insert(.pour(p.id)) }
        for k in d.keepouts { items.insert(.keepout(k.id)) }
        for dim in d.dimensions { items.insert(.dimension(dim.id)) }
        let primary: ECADPCBSelection? = items.first { if case .component = $0 { return true }; return false } ?? items.first
        s.setSelection(items, primary: primary, store: store)
        s.status = items.isEmpty ? "Nothing to select" : "Selected \(items.count) item\(items.count == 1 ? "" : "s")"
        needsDisplay = true
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if mods == [.command, .shift], key == "s" { session?.singleLayer.toggle(); needsDisplay = true; return true }
        if mods == [.command, .shift], key == "z", let store {
            do { try store.redo() } catch { session?.status = error.localizedDescription }
            needsDisplay = true; return true
        }
        if mods == [.command], key == "z", let store {
            do { try store.undo() } catch { session?.status = error.localizedDescription }
            needsDisplay = true; return true
        }
        if mods == [.command], key == "a", let store { selectAll(store); return true }
        if mods == [.command], key == "0" { fitBoard(); return true }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        guard let s = session, let store else { return }
        switch event.keyCode {
        case 48 where s.draft != nil: s.hud = true
        case 49:
            if s.draft != nil {
                switch s.corner {
                case .diagonalFirst: s.corner = .straightFirst
                case .straightFirst: s.corner = .horizontal
                case .horizontal: s.corner = .vertical
                case .vertical: s.corner = .diagonalFirst
                }
                if let p = s.pointer { s.requestPreview(p, store: store) }
            } else { spaceDown = true }
        case 53:
            if s.draft != nil { s.cancelRoute() }
            else if s.dimensionStart != nil { s.dimensionStart = nil; s.status = "Ready" }
            else if !s.vertices.isEmpty { s.vertices = []; s.status = "Ready" }
            else if marqueeStart != nil { marqueeStart = nil; marqueeCurrent = nil; marqueeBase = [] }
            else if s.tool != .select { s.cancelRoute() }
            else { s.setSelection([], primary: nil, store: store) }
        case 51, 117: s.deleteSelection(store: store)
        case 15: s.rotate(store: store)
        case 9 where s.draft != nil:
            if let p = s.pointer { s.addSegment(to: p, via: true, store: store) }
        case 36 where s.tool == .pour || s.tool == .outline || s.tool == .keepout: finishPolygon()
        case 3: fitBoard()
        default: super.keyDown(with: event)
        }
        needsDisplay = true
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spaceDown = false } else { super.keyUp(with: event) }
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let s = session, let store else { return nil }
        let p = eventPoint(event)
        guard let hit = select(at: p) else { return nil }
        if !s.effectiveSelection.contains(hit) {
            s.setSelection([hit], primary: hit, store: store)
        } else {
            s.setSelection(s.effectiveSelection, primary: hit, store: store)
        }
        footprintTarget = hit.componentID
        needsDisplay = true
        let menu = NSMenu()
        func item(_ title: String, _ action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self; menu.addItem(item)
        }
        let count = s.effectiveSelection.count
        let components = s.selectedComponents.count
        if components > 0 {
            item(components > 1 ? "Rotate \(components) Components 90°" : "Rotate 90°", #selector(rotateSelected))
            item(components > 1 ? "Flip \(components) Components" : "Flip to other side", #selector(flipSelected))
            item("Zoom to Selection", #selector(zoomSelected))
            if case .component = hit, let id = hit.componentID, count == 1 {
                item("Edit Footprint…", #selector(editFootprintSelected))
                item("Show in Schematic", #selector(showInSchematicSelected))
                _ = id
            }
            menu.addItem(.separator())
            item(components > 1 ? "Unplace \(components) Components" : "Unplace", #selector(deleteSelected))
        } else if case .pin = hit {
            item("Route from Pad", #selector(routeSelected))
            item("Zoom to Selection", #selector(zoomSelected))
            if let id = hit.componentID { footprintTarget = id; item("Edit Footprint…", #selector(editFootprintSelected)) }
        } else {
            item("Zoom to Selection", #selector(zoomSelected))
            menu.addItem(.separator())
            item("Delete \(count) Item\(count == 1 ? "" : "s")", #selector(deleteSelected))
        }
        return menu
    }
    private var footprintTarget: UUID?

    @objc private func rotateSelected() { if let store { session?.rotate(store: store) }; needsDisplay = true }
    @objc private func flipSelected() { if let store { session?.rotate(flip: true, store: store) }; needsDisplay = true }
    @objc private func deleteSelected() { if let store { session?.deleteSelection(store: store) }; needsDisplay = true }
    @objc private func zoomSelected() { zoomToSelection() }
    @objc private func editFootprintSelected() {
        if let id = footprintTarget ?? session?.selection?.componentID { session?.editingFootprint = id }
    }
    @objc private func showInSchematicSelected() {
        guard let s = session, let id = s.selection?.componentID,
              let c = store?.document.components.first(where: { $0.id == id }) else { return }
        store?.select(.component(id), from: .schematic)
        NotificationCenter.default.post(name: .circuitMakerShowInSchematic, object: c.id)
    }
    @objc private func routeSelected() {
        guard let s = session, let store, case let .pin(pin) = s.selection,
              let pad = ECADPCBGeometry.pads(doc).first(where: { $0.pin == pin }) else { return }
        s.cancelRoute()
        let layer: PCBLayer = (pad.pad.drillDiameter ?? 0) > 0 ? s.layer : (pad.placement.bottom ? .bottomCopper : .topCopper)
        s.startRoute(pin, point: pad.center, layer: layer, store: store); needsDisplay = true
    }
}

extension Notification.Name {
    static let circuitMakerShowInSchematic = Notification.Name("CircuitMaker.showInSchematic")
}
