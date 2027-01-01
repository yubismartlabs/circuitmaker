import Foundation

// KiCad Library, Module:Arduino_UNO_R3_WithMountingHoles.
// The original file and its CC BY-SA 4.0 license are bundled as resources.
enum UnoModule {
    static func boardOutline(_ footprint: PCBFootprint) -> [PCBPoint] {
        let outline: [(Double,Double)] = [(-27.94,-2.54),(38.1,-2.54),(38.1,0),(40.64,2.54),
            (40.64,35.31),(38.1,37.85),(38.1,49.28),(36.58,50.8),(-27.94,50.8)]
        return (outline + [outline[0]]).map { footprint.world(PCBPoint($0.0-6.35,$0.1-24.13)) }
    }
    private static let cached: PCBFootprint? = {
        guard let url = Bundle.module.url(forResource: "Arduino_UNO_R3_WithMountingHoles", withExtension: "kicad_mod"),
              let data = try? Data(contentsOf: url),
              let def = try? KiCadImporter.parse([url.lastPathComponent: data], source: "KiCad Library").first,
              let graphics = def.footprintGraphics, !def.pads.isEmpty else { return nil }
        // KiCad's symbol maps physical header numbers to these Uno signals.
        let signals: [String] = [
            "NC", "5V", "RESET", "3V3", "5V", "GND", "GND", "VIN",
            "A0", "A1", "A2", "A3", "A4", "A5",
            "D0", "D1", "D2", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10", "D11", "D12", "D13",
            "GND", "AREF", "A4", "A5"
        ]
        let labels: [String] = [
            "NC", "IOREF", "RESET", "3V3", "5V", "GND", "GND", "VIN",
            "A0", "A1", "A2", "A3", "SDA/A4", "SCL/A5",
            "D0/RX", "D1/TX", "D2", "D3", "D4", "D5", "D6", "D7", "D8", "D9", "D10", "D11", "D12", "D13",
            "GND", "AREF", "SDA", "SCL"
        ]
        let center = PCBPoint(6.35,24.13)
        let pads: [PCBPad] = def.pads.compactMap { pad in
            guard let n = Int(pad.number), (1...signals.count).contains(n) else { return nil }
            return PCBPad(number: signals[n-1],
                          position: PCBPoint(pad.position.x-center.x,pad.position.y-center.y),
                          width: pad.width, height: pad.height, drill: pad.drill, angle: -pad.angle,
                          shape: pad.shape, label: labels[n-1], unconnected: n == 1 ? true : nil)
        }
        var artwork = graphics.map { graphic -> FootprintGraphic in
            var g = graphic
            g.points = graphic.points.map { GraphicPoint(x: $0.x-center.x, y: $0.y-center.y) }
            return g
        }
        func point(_ x: Double, _ y: Double) -> GraphicPoint { GraphicPoint(x: x-center.x, y: y-center.y) }
        func fabRect(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
            artwork.append(FootprintGraphic(type: "rect", layer: "F.Fab",
                points: [point(x1,y1),point(x2,y2)], width: 0.18))
        }
        // Header housings and major board assemblies, shown on the fabrication overlay.
        for range in [1...8, 9...14, 15...22, 23...28, 29...32] {
            let group = def.pads.filter { (Int($0.number) ?? 0) != 0 && range.contains(Int($0.number) ?? 0) }
            guard let x1 = group.map({ $0.position.x }).min(), let x2 = group.map({ $0.position.x }).max(),
                  let y = group.first?.position.y else { continue }
            fabRect(x1-1.27,y-1.27,x2+1.27,y+1.27)
            for pad in group {
                fabRect(pad.position.x-0.45,y-0.45,pad.position.x+0.45,y+0.45)
            }
        }
        fabRect(-2,27,28,34) // ATmega328P package, illustrative body
        fabRect(-19,3,-13,9) // USB interface package
        fabRect(-27,31,-19,40) // DC jack body
        fabRect(-29,1,-17,9) // USB connector body
        artwork.append(FootprintGraphic(type: "text", layer: "F.Fab", points: [point(5,19)],
                                        width: 0.12, text: "ARDUINO UNO R3"))
        artwork.append(FootprintGraphic(type: "text", layer: "F.Fab", points: [point(13,30.5)],
                                        width: 0.12, text: "ATmega328P"))
        let holes = (def.holes ?? []).map {
            PCBMechanicalHole(position: PCBPoint($0.position.x-center.x,$0.position.y-center.y),
                              diameter: $0.diameter, drillOnBoard: false)
        }
        return PCBFootprint(id: "", name: "Arduino Uno R3 module", pads: pads, graphics: artwork,
                            holes: holes, isModule: true, internalConnections: true)
    }()
    static func footprint() -> PCBFootprint? { cached }
}
