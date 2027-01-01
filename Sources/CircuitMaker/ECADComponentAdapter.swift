import Foundation
import ECADCore

/// Converts the app's KiCad/SnapEDA definitions into independent ECAD instances.
/// The original library and circuit documents remain unchanged.
enum ECADComponentAdapter {
    static func component(from definition: ComponentDefinition, designator: String,
                          value: String? = nil, mpn: String? = nil,
                          sheetID: UUID = ECADSheet.rootID,
                          position: ECADPoint = .init(x: 0, y: 0)) throws -> ECADComponent {
        try definition.validate()
        func point(_ p: GraphicPoint) -> ECADPoint { ECADPoint(x: p.x, y: p.y) }
        func electrical(_ name: String) -> ElectricalType {
            switch name.lowercased() {
            case "input": return .input
            case "output", "tri_state": return .output
            case "power_in", "power_out", "power": return .power
            case "passive": return .passive
            case "bidirectional": return .bidirectional
            case "open_collector", "open_emitter": return .openCollector
            case "no_connect": return .noConnect
            default: return .unspecified
            }
        }
        func graphic(_ type: String, _ points: [GraphicPoint], _ text: String?) -> ECADGraphic? {
            let p = points.map(point)
            switch type {
            case "line" where p.count >= 2: return .line(p[0], p[1])
            case "rect" where p.count >= 2: return .rectangle(p[0], p[1])
            case "ellipse" where p.count >= 2: return .ellipse(p[0], p[1])
            case "arc" where p.count >= 3: return .arc(p[0], p[1], p[2])
            case "poly" where p.count >= 2, "polygon" where p.count >= 2: return .polyline(p)
            case "circle" where p.count >= 2:
                let radius = hypot(p[1].x-p[0].x, p[1].y-p[0].y)
                return .ellipse(ECADPoint(x: p[0].x-radius, y: p[0].y-radius),
                                ECADPoint(x: p[0].x+radius, y: p[0].y+radius))
            case "text" where !p.isEmpty: return .text(text ?? "", p[0])
            default: return nil
            }
        }
        let pins = definition.pins.map {
            SymbolPin(pinNumber: $0.number, pinName: $0.name, electricalType: electrical($0.electrical),
                      position: point($0.symbol), angle: $0.angle, length: $0.length)
        }
        let symbol = SchematicSymbol(pins: pins, graphics: definition.graphics.compactMap {
            graphic($0.type, $0.points, $0.text)
        })
        var pads = try definition.pads.map { pad -> ECADPad in
            let shape: PadShape
            switch pad.shape {
            case "rect": shape = .rect
            case "circle": shape = .circle
            case "oval": shape = .obround
            case "roundrect": shape = .roundrect
            default: throw ECADValidationError("Unsupported KiCad pad shape \(pad.shape) on pad \(pad.number).")
            }
            return ECADPad(padNumber: pad.number, position: point(pad.position),
                           size: ECADSize(width: pad.width, height: pad.height), shape: shape,
                           drillDiameter: pad.drill, rotation: -pad.angle)
        }
        let artwork = definition.footprintGraphics ?? []
        let silk = artwork.filter { $0.layer == "F.SilkS" }.compactMap { graphic($0.type, $0.points, $0.text) }
        let courtyardPoints = artwork.filter { $0.layer == "F.CrtYd" }.flatMap { $0.points.map(point) }
        var courtyard: ECADBounds? = courtyardPoints.isEmpty ? nil : ECADBounds(
            x: courtyardPoints.map(\.x).min()!, y: courtyardPoints.map(\.y).min()!,
            width: courtyardPoints.map(\.x).max()! - courtyardPoints.map(\.x).min()!,
            height: courtyardPoints.map(\.y).max()! - courtyardPoints.map(\.y).min()!)
        let generic = pads.isEmpty
        if generic {
            let half = (pins.count+1)/2
            pads = pins.enumerated().map { i,pin in
                let left = i < half, row = left ? i : i-half
                return ECADPad(padNumber: pin.pinNumber,
                               position: .init(x: left ? -3.81 : 3.81,y: (Double(row)-Double(half-1)/2)*2.54),
                               size: .init(width: 1.8,height: 1.8),shape: i == 0 ? .rect : .circle,drillDiameter: 0.9)
            }
            let height = max(3.0,Double(half)*2.54+1)
            courtyard = .init(x: -5.2,y: -height/2,width: 10.4,height: height)
        }
        return ECADComponent(designator: designator, value: value ?? definition.name, mpn: mpn,
                             symbol: symbol, footprint: ECADCore.PCBFootprint(pads: pads, courtyard: courtyard,
                                silkscreen: silk, needsReview: generic, holes: (definition.holes ?? []).map {
                                    .init(position: point($0.position),diameter: $0.diameter)
                                }, fabrication: artwork.filter { $0.layer == "F.Fab" }.compactMap { graphic($0.type, $0.points, $0.text) }),
                             sheetID: sheetID, schematicPosition: position)
    }
}
