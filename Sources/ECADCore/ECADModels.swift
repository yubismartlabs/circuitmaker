import Foundation
import CoreGraphics

/// Codable millimeter geometry with Core Graphics bridges for rendering.
public struct ECADPoint: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
    public init(_ point: CGPoint) { x = Double(point.x); y = Double(point.y) }
    public var cg: CGPoint { CGPoint(x: x, y: y) }
}
public struct ECADSize: Codable, Equatable, Sendable {
    public var width: Double
    public var height: Double
    public init(width: Double, height: Double) { self.width = width; self.height = height }
    public var cg: CGSize { CGSize(width: width, height: height) }
}
public struct ECADBounds: Codable, Equatable, Sendable {
    public var origin: ECADPoint
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = ECADPoint(x: x, y: y); self.width = width; self.height = height
    }
    public var cg: CGRect { CGRect(x: origin.x, y: origin.y, width: width, height: height) }
    public var isNull: Bool { cg.isNull }
    public var isInfinite: Bool { cg.isInfinite }
}

/// All planar coordinates and dimensions are in millimeters, with Y increasing downwards.
public enum ElectricalType: String, Codable, Sendable {
    case input, output, power, passive, bidirectional, openCollector, noConnect, unspecified
}

public struct SymbolPin: Codable, Equatable, Sendable {
    public var pinNumber: String
    public var pinName: String
    public var electricalType: ElectricalType
    public var position: ECADPoint
    public var angle: Double
    public var length: Double
    public init(pinNumber: String, pinName: String, electricalType: ElectricalType,
                position: ECADPoint, angle: Double = 0, length: Double = 2.54) {
        self.pinNumber = pinNumber; self.pinName = pinName; self.electricalType = electricalType
        self.position = position; self.angle = angle; self.length = length
    }
}

/// Serializable vector primitives. Arc points are start, midpoint and end.
public enum ECADGraphic: Codable, Equatable, Sendable {
    case line(ECADPoint, ECADPoint)
    case rectangle(ECADPoint, ECADPoint)
    case ellipse(ECADPoint, ECADPoint)
    case polyline([ECADPoint])
    case arc(ECADPoint, ECADPoint, ECADPoint)
    case text(String, ECADPoint)
}

public struct SchematicSymbol: Codable, Equatable, Sendable {
    public var pins: [SymbolPin]
    public var graphics: [ECADGraphic]
    public init(pins: [SymbolPin], graphics: [ECADGraphic] = []) {
        self.pins = pins; self.graphics = graphics
    }
}

public enum PCBLayer: String, Codable, CaseIterable, Sendable {
    case topCopper, bottomCopper, topSilkscreen, bottomSilkscreen, topSoldermask
    case bottomSoldermask, boardOutline, courtyard, fabrication, innerCopper1, innerCopper2
    public var isCopper: Bool { [.topCopper, .bottomCopper, .innerCopper1, .innerCopper2].contains(self) }
}
public enum PadShape: String, Codable, Sendable { case rect, circle, obround, roundrect }

public struct ECADPad: Codable, Equatable, Sendable {
    public var padNumber: String
    public var position: ECADPoint
    public var size: ECADSize
    public var shape: PadShape
    public var drillDiameter: Double?
    public var layer: PCBLayer
    public var rotation: Double
    public init(padNumber: String, position: ECADPoint, size: ECADSize, shape: PadShape = .rect,
                drillDiameter: Double? = nil, layer: PCBLayer = .topCopper, rotation: Double = 0) {
        self.padNumber = padNumber; self.position = position; self.size = size; self.shape = shape
        self.drillDiameter = drillDiameter; self.layer = layer; self.rotation = rotation
    }
}
public struct PCBFootprint: Codable, Equatable, Sendable {
    public var pads: [ECADPad]
    public var courtyard: ECADBounds?
    public var silkscreen: [ECADGraphic]
    public var needsReview: Bool
    public var holes: [ECADMechanicalHole]
    public var fabrication: [ECADGraphic]
    public init(pads: [ECADPad] = [], courtyard: ECADBounds? = nil, silkscreen: [ECADGraphic] = [],
                needsReview: Bool = false, holes: [ECADMechanicalHole] = [], fabrication: [ECADGraphic] = []) {
        self.pads = pads; self.courtyard = courtyard; self.silkscreen = silkscreen
        self.needsReview = needsReview
        self.holes = holes
        self.fabrication = fabrication
    }
    private enum CodingKeys: String, CodingKey { case pads, courtyard, silkscreen, needsReview, holes, fabrication }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pads = try c.decode([ECADPad].self,forKey: .pads)
        courtyard = try c.decodeIfPresent(ECADBounds.self,forKey: .courtyard)
        silkscreen = try c.decodeIfPresent([ECADGraphic].self,forKey: .silkscreen) ?? []
        needsReview = try c.decodeIfPresent(Bool.self,forKey: .needsReview) ?? false
        holes = try c.decodeIfPresent([ECADMechanicalHole].self,forKey: .holes) ?? []
        fabrication = try c.decodeIfPresent([ECADGraphic].self,forKey: .fabrication) ?? []
    }
}
public struct ECADMechanicalHole: Codable, Equatable, Sendable {
    public var position: ECADPoint
    public var diameter: Double
    public var drillOnBoard: Bool
    public init(position: ECADPoint, diameter: Double, drillOnBoard: Bool = true) {
        self.position = position; self.diameter = diameter; self.drillOnBoard = drillOnBoard
    }
}

/// Serializable representation of a three-dimensional transform.
public struct ECADVector3: Codable, Equatable, Sendable {
    public var x: Float
    public var y: Float
    public var z: Float
    public init(_ x: Float = 0, _ y: Float = 0, _ z: Float = 0) {
        self.x = x; self.y = y; self.z = z
    }
    public var simd: SIMD3<Float> { SIMD3(x, y, z) }
}
public struct Component3DAsset: Codable, Equatable, Sendable {
    public var file: String
    public var offset: ECADVector3
    /// Euler angles in degrees.
    public var rotation: ECADVector3
    public init(file: String, offset: ECADVector3 = .init(), rotation: ECADVector3 = .init()) {
        self.file = file; self.offset = offset; self.rotation = rotation
    }
}
public enum LifecycleStatus: String, Codable, Sendable {
    case active, nrnd, obsolete, unknown
}
/// A timestamped supplier snapshot. Refreshing it requires a distributor integration.
public struct PartSupplyInfo: Codable, Equatable, Sendable {
    public var manufacturer: String
    public var mpn: String
    public var distributor: String
    public var distributorSKU: String
    public var unitPrice: Decimal?
    public var currency: String?
    public var stockCount: Int?
    public var lifecycleStatus: LifecycleStatus
    public var updatedAt: Date?
    public init(manufacturer: String, mpn: String, distributor: String, distributorSKU: String,
                unitPrice: Decimal? = nil, currency: String? = nil, stockCount: Int? = nil,
                lifecycleStatus: LifecycleStatus = .unknown, updatedAt: Date? = nil) {
        self.manufacturer = manufacturer; self.mpn = mpn; self.distributor = distributor
        self.distributorSKU = distributorSKU; self.unitPrice = unitPrice; self.currency = currency
        self.stockCount = stockCount; self.lifecycleStatus = lifecycleStatus; self.updatedAt = updatedAt
    }
}
public struct ECADComponent: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var designator: String
    public var value: String
    public var mpn: String?
    public var sheetID: UUID
    public var schematicPosition: ECADPoint
    public var schematicRotation: Double
    public var supplyInfo: [PartSupplyInfo]
    public var symbol: SchematicSymbol
    public var footprint: PCBFootprint
    public var model3D: Component3DAsset?
    /// Estimated body height used by the 3D preview when no model is linked.
    public var bodyHeightMM: Double?
    /// Optional overrides for symbols whose pin numbers differ from physical pad numbers.
    public var pinToPadNumbers: [String: [String]]
    public init(id: UUID = UUID(), designator: String, value: String, mpn: String? = nil,
                symbol: SchematicSymbol, footprint: PCBFootprint = .init(),
                model3D: Component3DAsset? = nil, bodyHeightMM: Double? = nil, pinToPadNumbers: [String: [String]] = [:],
                sheetID: UUID = ECADSheet.rootID, supplyInfo: [PartSupplyInfo] = [],
                schematicPosition: ECADPoint = .init(x: 0, y: 0), schematicRotation: Double = 0) {
        self.id = id; self.designator = designator; self.value = value; self.mpn = mpn
        self.symbol = symbol; self.footprint = footprint; self.model3D = model3D
        self.bodyHeightMM = bodyHeightMM
        self.pinToPadNumbers = pinToPadNumbers
        self.sheetID = sheetID; self.supplyInfo = supplyInfo
        self.schematicPosition = schematicPosition; self.schematicRotation = schematicRotation
    }
    public func padNumbers(for pin: String) -> [String] { pinToPadNumbers[pin] ?? [pin] }
    public func schematicWorld(_ local: ECADPoint) -> ECADPoint {
        let a = schematicRotation * .pi / 180
        return ECADPoint(x: schematicPosition.x + local.x * cos(a) - local.y * sin(a),
                         y: schematicPosition.y + local.x * sin(a) + local.y * cos(a))
    }
}

public struct PinReference: Codable, Hashable, Comparable, Sendable {
    public var componentID: UUID
    public var pinNumber: String
    public init(_ componentID: UUID, _ pinNumber: String) {
        self.componentID = componentID; self.pinNumber = pinNumber
    }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.componentID != rhs.componentID { return lhs.componentID.uuidString < rhs.componentID.uuidString }
        return lhs.pinNumber < rhs.pinNumber
    }
}
public enum ECADWireEnd: Codable, Hashable, Sendable {
    case pin(PinReference)
    case junction(UUID)
    case port(UUID)
    /// An entry belongs to a child sheet and is visible on its parent sheet.
    case sheetEntry(UUID)
}
public struct ECADSheet: Codable, Equatable, Identifiable, Sendable {
    public static let rootID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public var id: UUID
    public var name: String
    public var parentID: UUID?
    /// Position of the sheet symbol on its parent sheet.
    public var position: ECADPoint
    public init(id: UUID = UUID(), name: String, parentID: UUID? = rootID,
                position: ECADPoint = .init(x: 0, y: 0)) {
        self.id = id; self.name = name; self.parentID = parentID
        self.position = position
    }
    private enum CodingKeys: String, CodingKey { case id, name, parentID, position }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
        parentID = try c.decodeIfPresent(UUID.self, forKey: .parentID)
        position = try c.decodeIfPresent(ECADPoint.self, forKey: .position) ?? .init(x: 0,y: 0)
    }
}
public enum PortScope: String, Codable, Sendable { case sheet, globalPower }
public struct ECADPort: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sheetID: UUID
    public var name: String
    public var scope: PortScope
    public var position: ECADPoint
    public init(id: UUID = UUID(), sheetID: UUID, name: String, scope: PortScope = .sheet,
                position: ECADPoint = .init(x: 0, y: 0)) {
        self.id = id; self.sheetID = sheetID; self.name = name; self.scope = scope
        self.position = position
    }
    private enum CodingKeys: String, CodingKey { case id, sheetID, name, scope, position }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self,forKey: .id); sheetID = try c.decode(UUID.self,forKey: .sheetID)
        name = try c.decode(String.self,forKey: .name); scope = try c.decode(PortScope.self,forKey: .scope)
        position = try c.decodeIfPresent(ECADPoint.self,forKey: .position) ?? .init(x: 0,y: 0)
    }
}
public struct ECADSheetEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var childSheetID: UUID
    public var portID: UUID
    public var position: ECADPoint
    public init(id: UUID = UUID(), childSheetID: UUID, portID: UUID,
                position: ECADPoint = .init(x: 0, y: 0)) {
        self.id = id; self.childSheetID = childSheetID; self.portID = portID
        self.position = position
    }
    private enum CodingKeys: String, CodingKey { case id, childSheetID, portID, position }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self,forKey: .id); childSheetID = try c.decode(UUID.self,forKey: .childSheetID)
        portID = try c.decode(UUID.self,forKey: .portID)
        position = try c.decodeIfPresent(ECADPoint.self,forKey: .position) ?? .init(x: 0,y: 0)
    }
}
public struct ECADJunction: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var position: ECADPoint
    public var sheetID: UUID
    public init(id: UUID = UUID(), position: ECADPoint, sheetID: UUID = ECADSheet.rootID) {
        self.id = id; self.position = position; self.sheetID = sheetID
    }
}
public struct ECADWire: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var from: ECADWireEnd
    public var to: ECADWireEnd
    public var points: [ECADPoint]
    public init(id: UUID = UUID(), from: ECADWireEnd, to: ECADWireEnd, points: [ECADPoint] = []) {
        self.id = id; self.from = from; self.to = to; self.points = points
    }
}
public struct ECADNetLabel: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var endpoint: ECADWireEnd
    public var sheetID: UUID
    public init(id: UUID = UUID(), name: String, endpoint: ECADWireEnd, sheetID: UUID = ECADSheet.rootID) {
        self.id = id; self.name = name; self.endpoint = endpoint; self.sheetID = sheetID
    }
}
/// Free-standing annotation text placed on a schematic sheet.
public struct ECADTextNote: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var text: String
    public var position: ECADPoint
    public var sheetID: UUID
    public init(id: UUID = UUID(), text: String, position: ECADPoint, sheetID: UUID = ECADSheet.rootID) {
        self.id = id; self.text = text; self.position = position; self.sheetID = sheetID
    }
}
/// A bus is a graphical bundle. Individual entries connect by signal name.
public struct ECADBus: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sheetID: UUID
    public var name: String
    public var points: [ECADPoint]
    public init(id: UUID = UUID(), sheetID: UUID, name: String, points: [ECADPoint]) {
        self.id = id; self.sheetID = sheetID; self.name = name; self.points = points
    }
    /// Expands names such as SPI[0..3]. Named harnesses can use arbitrary entry signals.
    public var signals: [String] {
        guard let regex = try? NSRegularExpression(pattern: #"^(.+)\[(-?[0-9]+)\.\.(-?[0-9]+)\]$"#),
              let match = regex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
              let baseRange = Range(match.range(at: 1),in: name),
              let aRange = Range(match.range(at: 2),in: name),
              let bRange = Range(match.range(at: 3),in: name),
              let a = Int(name[aRange]), let b = Int(name[bRange]),
              (-100_000...100_000).contains(a), (-100_000...100_000).contains(b), abs(a-b) < 1024 else { return [] }
        let base = String(name[baseRange]), step = a <= b ? 1 : -1
        return stride(from: a,through: b,by: step).map { "\(base)[\($0)]" }
    }
}
public struct ECADBusEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var busID: UUID
    public var endpoint: ECADWireEnd
    public var signal: String
    public var position: ECADPoint
    public init(id: UUID = UUID(), busID: UUID, endpoint: ECADWireEnd, signal: String, position: ECADPoint) {
        self.id = id; self.busID = busID; self.endpoint = endpoint; self.signal = signal; self.position = position
    }
}
public struct PCBPlacement: Codable, Equatable, Sendable {
    public var position: ECADPoint
    public var rotation: Double
    public var bottom: Bool
    public init(position: ECADPoint, rotation: Double = 0, bottom: Bool = false) {
        self.position = position; self.rotation = rotation; self.bottom = bottom
    }
    public func world(_ local: ECADPoint) -> ECADPoint {
        let radians = rotation * .pi / 180
        let x = bottom ? -local.x : local.x
        return ECADPoint(x: position.x + x * cos(radians) - local.y * sin(radians),
                       y: position.y + x * sin(radians) + local.y * cos(radians))
    }
}
public struct ECADTrace: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// A logical pin anchors the trace to its current net.
    public var anchor: PinReference
    public var layer: PCBLayer
    public var width: Double
    public var points: [ECADPoint]
    public var connectedPins: [PinReference]
    public init(id: UUID = UUID(), anchor: PinReference, layer: PCBLayer, width: Double, points: [ECADPoint],
                connectedPins: [PinReference] = []) {
        self.id = id; self.anchor = anchor; self.layer = layer; self.width = width; self.points = points
        self.connectedPins = connectedPins
    }
}
public struct ECADVia: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var anchor: PinReference
    public var position: ECADPoint
    public var diameter: Double
    public var drill: Double
    public init(id: UUID = UUID(), anchor: PinReference, position: ECADPoint, diameter: Double = 0.8, drill: Double = 0.4) {
        self.id = id; self.anchor = anchor; self.position = position; self.diameter = diameter; self.drill = drill
    }
}
public struct ECADPour: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var anchor: PinReference
    public var layer: PCBLayer
    public var boundary: [ECADPoint]
    public var clearance: Double
    public var thermalRelief: Bool
    public var priority: Int?
    public init(id: UUID = UUID(), anchor: PinReference, layer: PCBLayer, boundary: [ECADPoint],
                clearance: Double = 0.3, thermalRelief: Bool = true, priority: Int = 0) {
        self.id = id; self.anchor = anchor; self.layer = layer; self.boundary = boundary
        self.clearance = clearance; self.thermalRelief = thermalRelief
        self.priority = priority
    }
}
/// A copper-free region on a copper layer. Any copper shape touching the polygon is a DRC error.
public struct ECADKeepout: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var layer: PCBLayer
    public var boundary: [ECADPoint]
    public init(id: UUID = UUID(), layer: PCBLayer, boundary: [ECADPoint]) {
        self.id = id; self.layer = layer; self.boundary = boundary
    }
}
/// A linear PCB measurement annotation between two points.
public struct ECADDimension: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var start: ECADPoint
    public var end: ECADPoint
    public init(id: UUID = UUID(), start: ECADPoint, end: ECADPoint) {
        self.id = id; self.start = start; self.end = end
    }
    public var length: Double { hypot(end.x - start.x, end.y - start.y) }
}
/// A named design-rule set applied to nets whose names match any wildcard pattern.
/// Higher priority classes win when several patterns match. A net that matches no class
/// uses the board defaults in `ECADBoard`.
public struct ECADNetClass: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Exact net names or wildcard patterns using `*` and `?`. Matching is case-insensitive.
    public var patterns: [String]
    public var clearance: Double
    public var traceWidth: Double
    public var minTraceWidth: Double?
    public var viaDiameter: Double
    public var viaDrill: Double
    public var priority: Int
    public init(id: UUID = UUID(), name: String, patterns: [String], clearance: Double,
                traceWidth: Double, minTraceWidth: Double? = nil, viaDiameter: Double, viaDrill: Double,
                priority: Int = 0) {
        self.id = id; self.name = name; self.patterns = patterns; self.clearance = clearance
        self.traceWidth = traceWidth; self.minTraceWidth = minTraceWidth
        self.viaDiameter = viaDiameter; self.viaDrill = viaDrill; self.priority = priority
    }
    public func matches(_ net: String) -> Bool {
        patterns.contains { ECADWildcard.matches($0, net) }
    }
}
public enum ECADWildcard {
    /// Case-insensitive glob match supporting `*` and `?`.
    public static func matches(_ pattern: String, _ value: String) -> Bool {
        let p = Array(pattern.uppercased()), v = Array(value.uppercased())
        guard !p.isEmpty else { return v.isEmpty }
        var dp = Array(repeating: false, count: v.count + 1)
        dp[0] = true
        for c in p {
            var next = Array(repeating: false, count: v.count + 1)
            if c == "*" {
                next[0] = dp[0]
                if !v.isEmpty { for j in 1...v.count { next[j] = dp[j] || next[j - 1] } }
            } else if !v.isEmpty {
                for j in 1...v.count where dp[j - 1] && (c == "?" || c == v[j - 1]) { next[j] = true }
            }
            dp = next
        }
        return dp[v.count]
    }
}
/// Effective rule values for one net, resolved from net classes or board defaults.
public struct ECADNetRule: Equatable, Sendable {
    public var className: String
    public var netClassID: UUID?
    public var clearance: Double
    public var traceWidth: Double
    public var minTraceWidth: Double?
    public var viaDiameter: Double
    public var viaDrill: Double
    public init(className: String, netClassID: UUID?, clearance: Double, traceWidth: Double,
                minTraceWidth: Double?, viaDiameter: Double, viaDrill: Double) {
        self.className = className; self.netClassID = netClassID; self.clearance = clearance
        self.traceWidth = traceWidth; self.minTraceWidth = minTraceWidth
        self.viaDiameter = viaDiameter; self.viaDrill = viaDrill
    }
}
public enum ECADRules {
    public static let defaultClassName = "Default"
    public static func defaultRule(_ board: ECADBoard) -> ECADNetRule {
        .init(className: defaultClassName, netClassID: nil, clearance: board.clearance,
              traceWidth: board.traceWidth, minTraceWidth: nil,
              viaDiameter: board.viaDiameter, viaDrill: board.viaDrill)
    }
    public static func rule(for net: String?, board: ECADBoard) -> ECADNetRule {
        guard let net else { return defaultRule(board) }
        var winner: ECADNetClass?
        var winnerIndex = Int.max
        for (index, candidate) in board.netClasses.enumerated() where candidate.matches(net) {
            if winner == nil || candidate.priority > winner!.priority ||
                (candidate.priority == winner!.priority && index < winnerIndex) {
                winner = candidate; winnerIndex = index
            }
        }
        guard let c = winner else { return defaultRule(board) }
        return .init(className: c.name, netClassID: c.id, clearance: c.clearance, traceWidth: c.traceWidth,
                     minTraceWidth: c.minTraceWidth, viaDiameter: c.viaDiameter, viaDrill: c.viaDrill)
    }
    public static func rules(for nets: some Sequence<String>, board: ECADBoard) -> [String: ECADNetRule] {
        var result: [String: ECADNetRule] = [:]
        for name in nets { result[name] = rule(for: name, board: board) }
        return result
    }
    /// Required spacing between two nets is the larger of their resolved clearances.
    public static func clearance(between a: String?, and b: String?, board: ECADBoard) -> Double {
        max(rule(for: a, board: board).clearance, rule(for: b, board: board).clearance)
    }
    public static func maximumClearance(_ board: ECADBoard) -> Double {
        board.netClasses.map(\.clearance).reduce(board.clearance, max)
    }
}

public struct ECADBoard: Codable, Equatable, Sendable {
    public var outline: [ECADPoint] = [.init(x: 0,y: 0), .init(x: 80,y: 0), .init(x: 80,y: 60), .init(x: 0,y: 60)]
    public var copperLayers: [PCBLayer] = [.topCopper, .bottomCopper]
    public var clearance: Double = 0.25
    public var traceWidth: Double = 0.4
    public var viaDiameter: Double = 0.8
    public var viaDrill: Double = 0.4
    public var netClasses: [ECADNetClass] = []
    /// Minimum edge-to-edge spacing between drilled holes (pads, vias and mechanical holes).
    public var holeClearance: Double = 0.25
    /// Minimum copper ring around a plated pad or via drill.
    public var minAnnularRing: Double = 0.15
    /// Minimum gap between placed component courtyards. Zero flags overlap only.
    public var courtyardClearance: Double = 0
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case outline, copperLayers, clearance, traceWidth, viaDiameter, viaDrill, netClasses
        case holeClearance, minAnnularRing, courtyardClearance
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        outline = try c.decode([ECADPoint].self, forKey: .outline)
        copperLayers = try c.decode([PCBLayer].self, forKey: .copperLayers)
        clearance = try c.decode(Double.self, forKey: .clearance)
        traceWidth = try c.decode(Double.self, forKey: .traceWidth)
        viaDiameter = try c.decode(Double.self, forKey: .viaDiameter)
        viaDrill = try c.decode(Double.self, forKey: .viaDrill)
        netClasses = try c.decodeIfPresent([ECADNetClass].self, forKey: .netClasses) ?? []
        holeClearance = try c.decodeIfPresent(Double.self, forKey: .holeClearance) ?? 0.25
        minAnnularRing = try c.decodeIfPresent(Double.self, forKey: .minAnnularRing) ?? 0.15
        courtyardClearance = try c.decodeIfPresent(Double.self, forKey: .courtyardClearance) ?? 0
    }
}
public struct ECADDocument: Codable, Equatable, Sendable {
    public var formatVersion = 1
    public var components: [ECADComponent] = []
    public var sheets: [ECADSheet] = [.init(id: ECADSheet.rootID, name: "Root", parentID: nil)]
    public var ports: [ECADPort] = []
    public var sheetEntries: [ECADSheetEntry] = []
    public var buses: [ECADBus] = []
    public var busEntries: [ECADBusEntry] = []
    public var junctions: [ECADJunction] = []
    public var wires: [ECADWire] = []
    public var labels: [ECADNetLabel] = []
    /// Missing entries represent unplaced footprints.
    public var placements: [UUID: PCBPlacement] = [:]
    public var traces: [ECADTrace] = []
    public var board = ECADBoard()
    public var vias: [ECADVia] = []
    public var pours: [ECADPour] = []
    public var textNotes: [ECADTextNote] = []
    public var keepouts: [ECADKeepout] = []
    public var dimensions: [ECADDimension] = []
    public init() {}
    private enum CodingKeys: String, CodingKey {
        case formatVersion, components, sheets, ports, sheetEntries, buses, busEntries
        case junctions, wires, labels, placements, traces, board, vias, pours
        case textNotes, keepouts, dimensions
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self,forKey: .formatVersion)
        components = try c.decode([ECADComponent].self,forKey: .components)
        sheets = try c.decode([ECADSheet].self,forKey: .sheets)
        ports = try c.decode([ECADPort].self,forKey: .ports)
        sheetEntries = try c.decode([ECADSheetEntry].self,forKey: .sheetEntries)
        buses = try c.decodeIfPresent([ECADBus].self,forKey: .buses) ?? []
        busEntries = try c.decodeIfPresent([ECADBusEntry].self,forKey: .busEntries) ?? []
        junctions = try c.decode([ECADJunction].self,forKey: .junctions)
        wires = try c.decode([ECADWire].self,forKey: .wires); labels = try c.decode([ECADNetLabel].self,forKey: .labels)
        placements = try c.decode([UUID: PCBPlacement].self,forKey: .placements)
        traces = try c.decode([ECADTrace].self,forKey: .traces)
        board = try c.decodeIfPresent(ECADBoard.self,forKey: .board) ?? .init()
        vias = try c.decodeIfPresent([ECADVia].self,forKey: .vias) ?? []
        pours = try c.decodeIfPresent([ECADPour].self,forKey: .pours) ?? []
        textNotes = try c.decodeIfPresent([ECADTextNote].self,forKey: .textNotes) ?? []
        keepouts = try c.decodeIfPresent([ECADKeepout].self,forKey: .keepouts) ?? []
        dimensions = try c.decodeIfPresent([ECADDimension].self,forKey: .dimensions) ?? []
    }
}
public struct ECADNet: Equatable, Sendable {
    public var name: String
    public var pins: Set<PinReference>
}
public struct ECADAirwire: Equatable, Sendable {
    public var from: PinReference
    public var to: PinReference
    public var start: ECADPoint?
    public var end: ECADPoint?
}
public struct ECADSnapshot: Equatable, Sendable {
    public var document: ECADDocument
    public var nets: [String: ECADNet]
    public var airwires: [ECADAirwire]
    public var unplacedComponents: Set<UUID>
    public var warnings: [String]
    /// Effective design rules for every resolved net.
    public var netRules: [String: ECADNetRule] = [:]
}
public enum ECADProbeTarget: Equatable, Sendable {
    case component(UUID)
    case net(String)
    case pin(PinReference)
}
public enum ECADView: String, Sendable { case schematic, pcb, board3D }
/// Shared selection and focus information for all three views.
public struct ECADProbe: Equatable, Sendable {
    public var target: ECADProbeTarget
    public var source: ECADView
    public var sheetID: UUID?
    public var componentIDs: Set<UUID>
    public var pins: Set<PinReference>
    public var schematicCenter: ECADPoint?
    public var pcbCenter: ECADPoint?
}
