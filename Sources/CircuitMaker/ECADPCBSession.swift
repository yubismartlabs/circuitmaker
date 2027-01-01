import Foundation
import Observation
import ECADCore

enum ECADPCBTool: String, CaseIterable {
    case select = "Select", route = "Route", place = "Place", pour = "Pour", outline = "Outline"
    case via = "Via", keepout = "Keepout", dimension = "Dimension"
}
enum ECADPCBSelection: Equatable, Hashable {
    case component(UUID), pin(PinReference), trace(UUID), via(UUID), pour(UUID)
    case keepout(UUID), dimension(UUID)

    var componentID: UUID? {
        switch self {
        case let .component(id): return id
        case let .pin(pin): return pin.componentID
        default: return nil
        }
    }
}
struct ECADRouteDraft {
    var original: ECADDocument
    var document: ECADDocument
    var anchor: PinReference
    var start: ECADPoint
    var layer: PCBLayer
}
@Observable @MainActor final class ECADPCBSession {
    var tool = ECADPCBTool.select
    var layer = PCBLayer.topCopper
    var mode = ECADRoutingMode.walkaround
    var corner = ECADCorner.diagonalFirst
    var width = 0.4
    var viaDiameter = 0.8
    var viaDrill = 0.4
    var nextLayer = PCBLayer.bottomCopper
    var visible = Set(PCBLayer.allCases).subtracting([.courtyard])
    var singleLayer = false
    var showRats = true
    var hud = false
    var selection: ECADPCBSelection?
    var multiSelection: Set<ECADPCBSelection> = []
    var gridStep = 0.25
    var snapEnabled = true
    var gridVisible = true
    var placing: UUID?
    var pourAnchor: PinReference?
    var thermal = true
    var pourClearance = 0.3
    var pourPriority = 0
    var draft: ECADRouteDraft?
    var preview: ECADRoutePlan?
    var pointer: ECADPoint?
    var vertices: [ECADPoint] = []
    var dimensionStart: ECADPoint?
    var status = "Ready"
    var fitRequest = 0
    var focusRequest = 0
    var focusPoint: ECADPoint?
    var zoomRequest = 0
    var zoomToSelectionRequest = 0
    var issues: [ECADBoardIssue] = []
    var issueFilter: ECADBoardIssueKind?
    var editingFootprint: UUID?
    var showingRulesEditor = false
    var fills: [UUID: [ECADPourSpan]] = [:]
    var busy = false
    var autorouting = false
    @ObservationIgnored let camera = CanvasCamera()
    @ObservationIgnored private var previewTask: Task<ECADRoutePlan,Never>?
    @ObservationIgnored private var fillTask: Task<[UUID:[ECADPourSpan]],Never>?
    @ObservationIgnored var redraw: (() -> Void)?
    @ObservationIgnored private var checkTask: Task<[ECADBoardIssue],Never>?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var fillGeneration = UUID()

    func cancelRoute() {
        previewTask?.cancel(); previewTask = nil; generation = UUID()
        draft = nil; preview = nil; vertices = []; pointer = nil; busy = false; hud = false
        dimensionStart = nil
        if tool != .select { tool = .select }
        placing = nil
        status = "Ready"
    }
    func changed(_ store: ECADProjectStore) {
        let snap = store.snapshot, board = snap.document.board
        if !board.copperLayers.contains(layer) { layer = .topCopper }
        if !board.copperLayers.contains(nextLayer) || nextLayer == layer {
            nextLayer = layer == .bottomCopper ? .topCopper : .bottomCopper
        }
        pruneSelection(store)
        checkTask?.cancel()
        fillTask?.cancel(); fillGeneration = UUID()
        let token = fillGeneration
        let check = Task.detached(priority: .utility) { ECADBoardChecks.check(snap) }
        checkTask = check
        Task { [weak self] in
            let result = await check.value
            guard let self, self.fillGeneration == token, !check.isCancelled else { return }
            self.issues = result
            if let filter = self.issueFilter, !result.contains(where: { $0.kind == filter }) {
                self.issueFilter = nil
            }
            self.redraw?()
        }
        guard !snap.document.pours.isEmpty else { fills = [:]; return }
        let worker = Task.detached(priority: .utility) { () -> [UUID:[ECADPourSpan]] in
            var result: [UUID:[ECADPourSpan]] = [:]
            for pour in snap.document.pours where !Task.isCancelled { result[pour.id] = ECADPourEngine.fill(pour,snapshot: snap) }
            return result
        }
        fillTask = worker
        Task { [weak self] in
            let result = await worker.value
            guard let self, self.fillGeneration == token else { return }
            self.fills = result; self.redraw?()
        }
    }
    /// Drops selection entries whose underlying objects no longer exist (for example after undo).
    func pruneSelection(_ store: ECADProjectStore) {
        let document = store.document
        func valid(_ item: ECADPCBSelection) -> Bool {
            switch item {
            case let .component(id): return document.placements[id] != nil || document.components.contains(where: { $0.id == id })
            case let .pin(pin): return document.components.contains(where: { $0.id == pin.componentID })
            case let .trace(id): return document.traces.contains(where: { $0.id == id })
            case let .via(id): return document.vias.contains(where: { $0.id == id })
            case let .pour(id): return document.pours.contains(where: { $0.id == id })
            case let .keepout(id): return document.keepouts.contains(where: { $0.id == id })
            case let .dimension(id): return document.dimensions.contains(where: { $0.id == id })
            }
        }
        multiSelection = multiSelection.filter(valid)
        if let selection, !valid(selection) { self.selection = multiSelection.first }
        if let selection, !multiSelection.contains(selection) { multiSelection.insert(selection) }
    }
    func select(_ selection: ECADPCBSelection?, store: ECADProjectStore) {
        self.selection = selection
        multiSelection = selection.map { [$0] } ?? []
        propagate(selection, store: store)
    }
    /// Sets a multi-selection; `primary` drives the inspector and cross-probe target.
    func setSelection(_ items: Set<ECADPCBSelection>, primary: ECADPCBSelection?, store: ECADProjectStore) {
        var items = items
        let chosen: ECADPCBSelection?
        if let primary, items.contains(primary) { chosen = primary }
        else if let current = selection, items.contains(current) { chosen = current }
        else { chosen = items.first }
        if let chosen { items.insert(chosen) }
        multiSelection = items
        selection = chosen
        propagate(chosen, store: store)
    }
    func toggleSelection(_ item: ECADPCBSelection, store: ECADProjectStore) {
        var items = multiSelection
        if items.contains(item) {
            items.remove(item)
            let primary = selection == item ? items.first : selection
            setSelection(items, primary: primary, store: store)
        } else {
            items.insert(item)
            setSelection(items, primary: item, store: store)
        }
    }
    private func propagate(_ selection: ECADPCBSelection?, store: ECADProjectStore) {
        switch selection {
        case let .component(id): store.select(.component(id),from: .pcb)
        case let .pin(pin): store.select(.pin(pin),from: .pcb)
        case let .trace(id):
            if let pin = store.document.traces.first(where: { $0.id == id })?.anchor,
               let net = ECADRouter.net(for: pin,in: store.snapshot) { store.select(.net(net),from: .pcb) }
        case let .via(id):
            if let pin = store.document.vias.first(where: { $0.id == id })?.anchor,
               let net = ECADRouter.net(for: pin,in: store.snapshot) { store.select(.net(net),from: .pcb) }
        case let .pour(id):
            if let pour = store.document.pours.first(where: { $0.id == id }) {
                pourAnchor = pour.anchor; pourClearance = pour.clearance
                thermal = pour.thermalRelief; pourPriority = pour.priority ?? 0
                if let net = ECADRouter.net(for: pour.anchor,in: store.snapshot) { store.select(.net(net),from: .pcb) }
            }
        case .keepout, .dimension, nil: store.select(nil,from: .pcb)
        }
    }
    var selectedComponents: [UUID] {
        Array(Set(multiSelection.compactMap(\.componentID))).sorted { $0.uuidString < $1.uuidString }
    }
    var effectiveSelection: Set<ECADPCBSelection> {
        if multiSelection.isEmpty, let selection { return [selection] }
        return multiSelection
    }
    func choosePourNet(_ name: String, store: ECADProjectStore) {
        guard let net = store.nets[name], let pin = net.pins.sorted().first else {
            pourAnchor = nil; return
        }
        pourAnchor = pin
        pourClearance = ECADRules.rule(for: name, board: store.document.board).clearance
    }
    func startRoute(_ pin: PinReference, point: ECADPoint, layer: PCBLayer, store: ECADProjectStore) {
        let net = ECADRouter.net(for: pin, in: store.snapshot)
        let rule = ECADRules.rule(for: net, board: store.document.board)
        width = rule.traceWidth; viaDiameter = rule.viaDiameter; viaDrill = rule.viaDrill
        self.layer = layer
        draft = .init(original: store.document,document: store.document,anchor: pin,start: point,layer: layer)
        select(.pin(pin),store: store); tool = .route
        let prefix = net.map { "\($0) · \(rule.className) (\(String(format: "%.2f", rule.clearance)) mm)" } ?? rule.className
        status = "\(prefix). Click a matching pad to finish, or add a corner. V places a via."
    }
    @discardableResult
    func unroute(store: ECADProjectStore) -> Int {
        let traces = store.document.traces.count, vias = store.document.vias.count
        guard traces + vias > 0 else { status = "No routed copper to remove."; return 0 }
        cancelRoute()
        do {
            try store.update { $0.traces = []; $0.vias = [] }
            select(nil, store: store)
            status = "Removed \(traces) traces and \(vias) vias"
            return traces + vias
        } catch { status = error.localizedDescription; return 0 }
    }
    func autoroute(store: ECADProjectStore) {
        guard !autorouting else { return }
        cancelRoute()
        autorouting = true
        let snapshot = store.snapshot
        status = "Autorouting…"
        let worker = Task.detached(priority: .userInitiated) {
            ECADAutorouter.route(snapshot, options: .init())
        }
        Task { [weak self] in
            let result = await worker.value
            guard let self else { return }
            self.autorouting = false
            guard store.document == snapshot.document else {
                self.status = "Document changed while autorouting; result discarded."
                return
            }
            if result.routed > 0 {
                do { try store.update { $0 = result.document } }
                catch { self.status = error.localizedDescription; return }
            }
            var summary = "Autoroute: \(result.routed) routed, \(result.skipped) already connected, \(result.failures.count) failed · +\(result.addedTraces) traces, +\(result.addedVias) vias, \(String(format: "%.1f", result.addedLength)) mm"
            if let failure = result.failures.first {
                summary += " · \(failure.net): \(failure.reason)"
            }
            self.status = summary
            self.redraw?()
        }
    }
    func requestPreview(_ point: ECADPoint, store: ECADProjectStore) {
        pointer = point
        guard let draft else { return }
        previewTask?.cancel(); generation = UUID()
        let token = generation, snap = store.snapshot, width = width, mode = mode, corner = corner
        let worker = Task.detached(priority: .userInitiated) {
            do { try await Task.sleep(nanoseconds: 45_000_000) }
            catch { return ECADRoutePlan(points: [],replacements: [],valid: false,message: "Cancelled") }
            return ECADRouter.plan(from: draft.start,to: point,anchor: draft.anchor,layer: draft.layer,
                                   width: width,mode: mode,corner: corner,snapshot: snap,document: draft.document)
        }
        previewTask = worker
        Task { [weak self] in
            let result = await worker.value
            guard let self, self.generation == token, !worker.isCancelled else { return }
            self.preview = result; self.redraw?()
        }
    }
    func addSegment(to point: ECADPoint, finish: PinReference? = nil, via: Bool = false, store: ECADProjectStore) {
        guard let current = draft, !busy else { return }
        guard current.original == store.document else { cancelRoute(); status = "Document changed. Start routing again."; return }
        if let finish, ECADRouter.net(for: finish,in: store.snapshot) != ECADRouter.net(for: current.anchor,in: store.snapshot) {
            status = "Choose a pad on the same net."; return
        }
        if via && (nextLayer == current.layer || !store.document.board.copperLayers.contains(nextLayer) ||
                    viaDrill <= 0 || viaDiameter <= viaDrill) {
            status = "Choose a different layer and valid via dimensions."; return
        }
        busy = true; previewTask?.cancel(); generation = UUID()
        let token = generation
        let snap = store.snapshot, width = width, mode = mode, corner = corner
        let worker = Task.detached(priority: .userInitiated) {
            ECADRouter.plan(from: current.start,to: point,anchor: current.anchor,layer: current.layer,
                            width: width,mode: mode,corner: corner,snapshot: snap,document: current.document)
        }
        let diameter = viaDiameter, drill = viaDrill, targetLayer = nextLayer
        Task { [weak self] in
            let plan = await worker.value
            guard let self, self.generation == token, self.busy, self.draft?.anchor == current.anchor,
                  self.draft?.document == current.document else { return }
            self.busy = false
            guard plan.valid else { self.status = plan.message; self.preview = plan; return }
            guard store.document == current.original else { self.cancelRoute(); self.status = "Document changed. Start routing again."; return }
            var doc = current.document
            for replacement in plan.replacements {
                if let i = doc.traces.firstIndex(where: { $0.id == replacement.id }) { doc.traces[i] = replacement }
            }
            if plan.points.count >= 2 && ECADGeometry.distance(plan.points[0],plan.points.last!) > 0.000001 {
                doc.traces.append(.init(anchor: current.anchor,layer: current.layer,width: width,points: plan.points,
                                        connectedPins: finish.map { [$0] } ?? []))
            }
            if via {
                let v = ECADVia(anchor: current.anchor,position: point,diameter: diameter,drill: drill)
                guard ECADRouter.viaIsClear(v,snapshot: snap,document: doc) else {
                    self.status = "Via violates clearance or hole spacing."; return
                }
                doc.vias.append(v)
            }
            if finish != nil {
                do {
                    try store.update { d in d.traces = doc.traces; d.vias = doc.vias }
                    self.cancelRoute(); self.status = "Route committed"
                    if let finish { self.select(.pin(finish),store: store) }
                } catch { self.status = error.localizedDescription }
            } else {
                let newLayer = via ? targetLayer : current.layer
                self.draft = .init(original: current.original,document: doc,anchor: current.anchor,start: point,layer: newLayer)
                self.layer = newLayer
                if via { self.nextLayer = current.layer }
                self.preview = nil; self.status = via ? "Via placed. Continue on the new layer." : "Corner added."
            }
        }
    }
    func move(_ id: UUID, placement: PCBPlacement?, store: ECADProjectStore) {
        do {
            try store.update { d in
                let old = d.placements[id]
                d.placements[id] = placement
                if old != nil && old != placement { Self.detachTraces(component: id, in: &d) }
            }
            status = "Placement updated"
        } catch { status = error.localizedDescription }
    }
    /// Applies multiple placement edits as a single undoable update.
    func moveMany(_ placements: [UUID: PCBPlacement], store: ECADProjectStore) {
        guard !placements.isEmpty else { return }
        do {
            try store.update { d in
                for (id, placement) in placements {
                    let old = d.placements[id]
                    d.placements[id] = placement
                    if old != nil && old != placement { Self.detachTraces(component: id, in: &d) }
                }
            }
            status = placements.count == 1 ? "Placement updated" : "\(placements.count) placements updated"
        } catch { status = error.localizedDescription }
    }
    private static func detachTraces(component id: UUID, in d: inout ECADDocument) {
        for i in d.traces.indices {
            if d.traces[i].anchor.componentID == id { d.traces[i].connectedPins = [] }
            else { d.traces[i].connectedPins.removeAll { $0.componentID == id } }
        }
    }
    func deleteSelection(store: ECADProjectStore) {
        let items = effectiveSelection
        guard !items.isEmpty else { return }
        do {
            try store.update { d in
                for item in items {
                    switch item {
                    case let .component(id):
                        d.placements.removeValue(forKey: id)
                        Self.detachTraces(component: id, in: &d)
                    case .pin: break
                    case let .trace(id): d.traces.removeAll { $0.id == id }
                    case let .via(id): d.vias.removeAll { $0.id == id }
                    case let .pour(id): d.pours.removeAll { $0.id == id }
                    case let .keepout(id): d.keepouts.removeAll { $0.id == id }
                    case let .dimension(id): d.dimensions.removeAll { $0.id == id }
                    }
                }
            }
            select(nil,store: store)
            status = items.count == 1 ? "Selection removed" : "\(items.count) items removed"
        } catch { status = error.localizedDescription }
    }
    func rotate(flip: Bool = false, store: ECADProjectStore) {
        let components = selectedComponents
        guard !components.isEmpty else { return }
        var updates: [UUID: PCBPlacement] = [:]
        for id in components {
            guard var p = store.document.placements[id] else { continue }
            if flip { p.bottom.toggle() } else { p.rotation = (p.rotation+90).truncatingRemainder(dividingBy: 360) }
            updates[id] = p
        }
        moveMany(updates, store: store)
    }
}

enum PCBLayerNaming {
    static func name(_ layer: PCBLayer) -> String {
        switch layer {
        case .topCopper: return "Top Copper"
        case .bottomCopper: return "Bottom Copper"
        case .innerCopper1: return "Inner Copper 1"
        case .innerCopper2: return "Inner Copper 2"
        case .topSilkscreen: return "Top Silkscreen"
        case .bottomSilkscreen: return "Bottom Silkscreen"
        case .topSoldermask: return "Top Soldermask"
        case .bottomSoldermask: return "Bottom Soldermask"
        case .boardOutline: return "Board Outline"
        case .courtyard: return "Courtyard"
        case .fabrication: return "Fabrication"
        }
    }
    /// Layers shown in browser lists, in display order.
    static func browserLayers(board: ECADBoard) -> [PCBLayer] {
        board.copperLayers + [.topSilkscreen, .bottomSilkscreen, .topSoldermask, .bottomSoldermask, .boardOutline, .courtyard, .fabrication]
    }
}
