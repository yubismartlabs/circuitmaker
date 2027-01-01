import Foundation
import ECADCore

struct ECADDisplayPad {
    var component: UUID
    var pin: PinReference?
    var pad: ECADPad
    var placement: PCBPlacement
    var center: ECADPoint { placement.world(pad.position) }
    var layers: [PCBLayer] {
        if (pad.drillDiameter ?? 0) > 0 { return [.topCopper,.bottomCopper] }
        return [placement.bottom ? .bottomCopper : .topCopper]
    }
}
enum ECADPCBGeometry {
    static func pads(_ d: ECADDocument) -> [ECADDisplayPad] {
        d.components.flatMap { c -> [ECADDisplayPad] in
            guard let placement = d.placements[c.id] else { return [] }
            return c.footprint.pads.map { pad in
                let pin = c.symbol.pins.first { c.padNumbers(for: $0.pinNumber).contains(pad.padNumber) }
                return .init(component: c.id,pin: pin.map { PinReference(c.id,$0.pinNumber) },pad: pad,placement: placement)
            }
        }
    }
    static func pad(at p: ECADPoint, in d: ECADDocument, tolerance: Double, layer: PCBLayer? = nil) -> ECADDisplayPad? {
        pads(d).filter { pad in
            guard let layer else { return true }
            return (pad.pad.drillDiameter ?? 0) > 0 || pad.layers.contains(layer)
        }.compactMap { pad -> (ECADDisplayPad,Double)? in
            let poly = ECADGeometry.padPolygon(pad.pad,placement: pad.placement)
            let distance = ECADGeometry.inside(p,poly) ? 0 : ECADGeometry.distance(p,pad.center)
            let radius = max(pad.pad.size.width,pad.pad.size.height)/2
            guard distance <= radius+tolerance else { return nil }
            return (pad,ECADGeometry.distance(p,pad.center))
        }.min { $0.1 < $1.1 }?.0
    }
    static func trace(at p: ECADPoint, in d: ECADDocument, tolerance: Double, layer: PCBLayer) -> UUID? {
        d.traces.filter { $0.layer == layer }.compactMap { t -> (UUID,Double)? in
            let distance = zip(t.points,t.points.dropFirst()).map { ECADGeometry.pointSegment(p,$0.0,$0.1) }.min() ?? .infinity
            return distance <= tolerance+t.width/2 ? (t.id,distance) : nil
        }.min { $0.1 < $1.1 }?.0
    }
    static func componentBounds(_ c: ECADComponent, placement: PCBPlacement) -> [ECADPoint] {
        if let b = c.footprint.courtyard {
            return ECADGeometry.courtyardPolygon(b,placement: placement)
        }
        let p = c.footprint.pads.map(\.position)
        let b = ECADBox(p,margin: 1.5)
        return [.init(x: b.minX,y: b.minY),.init(x: b.maxX,y: b.minY),
                .init(x: b.maxX,y: b.maxY),.init(x: b.minX,y: b.maxY)].map(placement.world)
    }
    static func component(at p: ECADPoint, in d: ECADDocument) -> UUID? {
        d.components.reversed().first { c in
            guard let placement = d.placements[c.id] else { return false }
            return ECADGeometry.inside(p,componentBounds(c,placement: placement))
        }?.id
    }
}
