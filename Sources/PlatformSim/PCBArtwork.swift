import Foundation

enum PCBArtwork {
    static func generic(kind: PartKind, pads: [PCBPad]) -> [FootprintGraphic] {
        guard !pads.isEmpty else { return [] }
        func p(_ x: Double, _ y: Double) -> GraphicPoint { GraphicPoint(x: x, y: y) }
        func graphic(_ type: String, _ layer: String, _ points: [GraphicPoint], _ width: Double = 0.12) -> FootprintGraphic {
            FootprintGraphic(type: type, layer: layer, points: points, width: width)
        }
        let minX = pads.map { $0.position.x - $0.width/2 }.min() ?? -1
        let maxX = pads.map { $0.position.x + $0.width/2 }.max() ?? 1
        let minY = pads.map { $0.position.y - $0.height/2 }.min() ?? -1
        let maxY = pads.map { $0.position.y + $0.height/2 }.max() ?? 1
        let cx = (minX+maxX)/2, cy = (minY+maxY)/2
        var result: [FootprintGraphic] = []
        // Keep the silk outside the pad openings. Fab outlines describe the body.
        let margin = 0.45
        if kind == .resistor && pads.count == 2 {
            result.append(graphic("rect", "F.SilkS", [p(cx-1.7,cy-0.85),p(cx+1.7,cy+0.85)]))
        } else if kind == .led && pads.count == 2 {
            result.append(graphic("circle", "F.SilkS", [p(cx,cy),p(cx+2.8,cy)]))
        } else {
            result.append(graphic("rect", "F.SilkS", [p(minX-margin,minY-margin),p(maxX+margin,maxY+margin)]))
        }
        result.append(graphic("rect", "F.CrtYd", [p(minX-0.9,minY-0.9),p(maxX+0.9,maxY+0.9)], 0.05))
        if kind == .resistor && pads.count == 2 {
            result.append(graphic("rect", "F.Fab", [p(cx-1.7,cy-0.85),p(cx+1.7,cy+0.85)]))
            for pad in pads {
                let end = pad.position.x < cx ? cx-1.7 : cx+1.7
                result.append(graphic("line", "F.Fab", [p(pad.position.x,pad.position.y),p(end,cy)], 0.1))
            }
        } else if kind == .led || kind == .rgb || kind == .buzzer || kind == .pot {
            let radius = kind == .led || kind == .rgb ? 2.5 : max(1.5, min(maxX-minX,maxY-minY)/2)
            result.append(graphic("circle", "F.Fab", [p(cx,cy),p(cx+radius,cy)], 0.1))
            if kind == .led {
                result.append(graphic("line", "F.Fab", [p(cx+radius*0.7,cy-radius*0.7),p(cx+radius*0.7,cy+radius*0.7)], 0.1))
            }
        } else {
            result.append(graphic("rect", "F.Fab", [p(minX,minY),p(maxX,maxY)], 0.1))
            if let first = pads.first {
                let a = first.position
                result.append(graphic("circle", "F.Fab", [p(a.x+1.2,a.y),p(a.x+1.5,a.y)], 0.1))
            }
        }
        return result
    }
    static func graphics(_ footprint: PCBFootprint) -> [FootprintGraphic] {
        if let graphics = footprint.graphics, !graphics.isEmpty { return graphics }
        return generic(kind: .custom, pads: footprint.pads)
    }
    static func bodies(_ footprint: PCBFootprint) -> [[PCBPoint]] {
        if footprint.isModule == true { return [UnoModule.boardOutline(footprint)] }
        var closed: [[PCBPoint]] = [], segments: [[PCBPoint]] = []
        for graphic in graphics(footprint) where graphic.layer == "F.Fab" {
            for path in paths(graphic, footprint: footprint) where path.count >= 2 {
                if let first = path.first, let last = path.last, PCBGeometry.distance(first,last) < 0.01 {
                    closed.append(path)
                } else { segments.append(path) }
            }
        }
        if segments.count > 500 { return closed }
        while !segments.isEmpty {
            var chain = segments.removeFirst()
            while let end = chain.last, let start = chain.first, PCBGeometry.distance(end,start) > 0.01 {
                guard let i = segments.firstIndex(where: {
                    guard let a = $0.first, let b = $0.last else { return false }
                    return min(PCBGeometry.distance(end,a),PCBGeometry.distance(end,b)) < 0.03
                }) else { break }
                let next = segments.remove(at: i)
                if let first = next.first, PCBGeometry.distance(end,first) < 0.03 {
                    chain += next.dropFirst()
                } else { chain += next.reversed().dropFirst() }
            }
            if let a = chain.first, let b = chain.last, chain.count >= 4, PCBGeometry.distance(a,b) < 0.03 {
                closed.append(chain)
            }
        }
        return closed
    }
    static func paths(_ graphic: FootprintGraphic, footprint: PCBFootprint) -> [[PCBPoint]] {
        let points = graphic.points.map { PCBPoint($0.x,$0.y) }
        guard let a = points.first else { return [] }
        var local: [PCBPoint]
        switch graphic.type {
        case "line": guard points.count >= 2 else { return [] }; local = Array(points.prefix(2))
        case "rect":
            guard points.count >= 2 else { return [] }
            let b = points[1]
            local = [a,PCBPoint(b.x,a.y),b,PCBPoint(a.x,b.y),a]
        case "circle":
            guard points.count >= 2 else { return [] }
            let r = PCBGeometry.distance(a,points[1])
            local = (0...64).map { i in
                let angle = Double(i)*2*Double.pi/64
                return PCBPoint(a.x+r*cos(angle),a.y+r*sin(angle))
            }
        case "polygon":
            guard points.count >= 3 else { return [] }; local = points + [a]
        case "arc":
            guard points.count >= 3 else { return [] }
            let b = points[1], c = points[2]
            let d = 2*(a.x*(b.y-c.y)+b.x*(c.y-a.y)+c.x*(a.y-b.y))
            guard abs(d) > 1e-8 else { return [points.map(footprint.world)] }
            let aa = a.x*a.x+a.y*a.y, bb = b.x*b.x+b.y*b.y, cc = c.x*c.x+c.y*c.y
            let center = PCBPoint((aa*(b.y-c.y)+bb*(c.y-a.y)+cc*(a.y-b.y))/d,
                                  (aa*(c.x-b.x)+bb*(a.x-c.x)+cc*(b.x-a.x))/d)
            let start = atan2(a.y-center.y,a.x-center.x), mid = atan2(b.y-center.y,b.x-center.x)
            let end = atan2(c.y-center.y,c.x-center.x)
            func positive(_ x: Double) -> Double {
                let turn = 2*Double.pi
                return (x.truncatingRemainder(dividingBy: turn)+turn).truncatingRemainder(dividingBy: turn)
            }
            let ccw = positive(end-start), through = positive(mid-start)
            let sweep = through <= ccw ? ccw : ccw-2*Double.pi
            let radius = PCBGeometry.distance(a,center)
            local = (0...32).map { i in
                let angle = start+sweep*Double(i)/32
                return PCBPoint(center.x+radius*cos(angle),center.y+radius*sin(angle))
            }
        default: return []
        }
        return [local.map(footprint.world)]
    }
}
