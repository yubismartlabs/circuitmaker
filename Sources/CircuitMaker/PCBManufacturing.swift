import Foundation

enum PCBManufacturing {
    static func exportAssembly(_ board: PCBLayout, circuit: Circuit, to directory: URL) throws {
        func csv(_ fields: [String]) -> String {
            fields.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: ",")
        }
        let parts = Dictionary(circuit.parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var placement = [csv(["Designator", "Component", "Footprint", "X mm", "Y mm from top", "Rotation degrees"])]
        var groups: [String: [String]] = [:]
        for f in board.footprints where f.placed {
            guard let part = parts[f.id] else { continue }
            let ref = f.reference ?? circuit.designators[f.id] ?? f.id
            placement.append(csv([ref, part.title, f.name, String(format: "%.3f", f.x),
                                  String(format: "%.3f", f.y), String(format: "%.1f", f.rotation)]))
            let value = part.kind == .resistor ? "\(Int(part.value)) ohm" : ""
            groups[part.title + "\t" + value + "\t" + f.name, default: []].append(ref)
        }
        var bom = [csv(["Component", "Value", "Footprint", "Quantity", "Designators"])]
        for (key, refs) in groups.sorted(by: { $0.key < $1.key }) {
            let fields = key.components(separatedBy: "\t")
            bom.append(csv([fields[0], fields[1], fields[2], String(refs.count), refs.sorted().joined(separator: " ")]))
        }
        for (name, lines) in [("Placement.csv", placement), ("BOM.csv", bom)] {
            try (lines + [""]).joined(separator: "\n").write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }
    static func export(_ board: PCBLayout, to directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        func coordinate(_ p: PCBPoint) -> String {
            let x = Int((p.x * 1000).rounded()), y = Int(((board.height-p.y)*1000).rounded())
            return "X\(x)Y\(y)"
        }
        func header(_ function: String) -> [String] {
            ["G04 CircuitMaker fabrication output*", "%TF.FileFunction,\(function)*%",
             "%FSLAX33Y33*%", "%MOMM*%", "G01*"]
        }
        func write(_ lines: [String], _ name: String) throws {
            try (lines + ["M02*", ""]).joined(separator: "\n")
                .write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        func flash(_ p: PCBPoint, aperture: Int) -> String { "D\(aperture)*\(coordinate(p))D03*" }
        func region(_ points: [PCBPoint]) -> [String] {
            guard let first = points.first else { return [] }
            return ["G36*", "\(coordinate(first))D02*"] +
                (Array(points.dropFirst()) + [first]).map { "\(coordinate($0))D01*" } + ["G37*"]
        }
        for layer in CopperLayer.allCases {
            for mask in [false, true] {
                let side = layer == .top ? "Top" : "Bot"
                var lines = header(mask ? "Soldermask,\(side)" : "Copper,L\(layer == .top ? 1 : 2),\(side)")
                var apertures: [Int: Int] = [:]
                func aperture(_ diameter: Double) -> Int {
                    let key = Int((diameter * 1000).rounded())
                    if let existing = apertures[key] { return existing }
                    let code = 10 + apertures.count
                    apertures[key] = code
                    return code
                }
                // A small aperture is used for region boundaries.
                _ = aperture(0.1)
                var commands: [String] = []
                for f in board.footprints where f.placed {
                    for pad in f.pads where layer == .top || (pad.drill ?? 0) > 0 {
                        var p = pad
                        if mask { p.width += 0.1; p.height += 0.1 }
                        if p.shape == "circle" && abs(p.width-p.height) < 0.001 {
                            commands.append(flash(f.world(p.position), aperture: aperture(p.width)))
                        } else {
                            commands += ["D10*"] + region(PCBGeometry.padPolygon(p, footprint: f))
                        }
                    }
                }
                if !mask {
                    for via in board.vias {
                        commands.append(flash(via.point, aperture: aperture(via.diameter)))
                    }
                    for trace in board.traces where trace.layer == layer {
                        guard let first = trace.points.first else { continue }
                        commands += ["D\(aperture(trace.width))*", "\(coordinate(first))D02*"]
                        commands += trace.points.dropFirst().map { "\(coordinate($0))D01*" }
                    }
                }
                let definitions = apertures.map { key, code in
                    "%ADD\(code)C,\(String(format: "%.3f", Double(key)/1000))*%"
                }
                lines += definitions.sorted() + commands
                try write(lines, (mask ? "Mask-" : "Copper-") + layer.rawValue + ".gbr")
            }
        }
        var outline = header("Profile,NP") + ["%ADD10C,0.100*%", "D10*"]
        let corners = [PCBPoint(0,0), PCBPoint(board.width,0), PCBPoint(board.width,board.height),
                       PCBPoint(0,board.height), PCBPoint(0,0)]
        outline += ["\(coordinate(corners[0]))D02*"] + corners.dropFirst().map { "\(coordinate($0))D01*" }
        try write(outline, "Outline.gbr")
        var silk = header("Legend,Top")
        var silkWidths: [Int: Int] = [:], silkCommands: [String] = []
        func silkAperture(_ width: Double) -> String {
            let key = Int((max(0.05, min(2, width))*1000).rounded())
            if let code = silkWidths[key] { return "D\(code)*" }
            let code = 10 + silkWidths.count; silkWidths[key] = code
            return "D\(code)*"
        }
        func stroke(_ a: PCBPoint, _ b: PCBPoint) {
            silkCommands += ["\(coordinate(a))D02*", "\(coordinate(b))D01*"]
        }
        for f in board.footprints where f.placed {
            for graphic in PCBArtwork.graphics(f) where graphic.layer == "F.SilkS" {
                silkCommands.append(silkAperture(graphic.width))
                if ["reference","value","text"].contains(graphic.type), let point = graphic.points.first {
                    let text = graphic.type == "reference" ? (f.reference ?? "REF") :
                        graphic.type == "value" ? f.name : (graphic.text ?? "")
                    for (a,b) in PCBMarkings.strokes(text, center: f.world(PCBPoint(point.x,point.y))) { stroke(a,b) }
                } else {
                    for points in PCBArtwork.paths(graphic, footprint: f) {
                        for (a,b) in zip(points,points.dropFirst()) { stroke(a,b) }
                    }
                }
            }
            if let ref = f.reference, !PCBArtwork.graphics(f).contains(where: { $0.type == "reference" && $0.layer == "F.SilkS" }) {
                silkCommands.append(silkAperture(0.12))
                for (a,b) in PCBMarkings.strokes(ref, footprint: f, boardHeight: board.height) { stroke(a,b) }
            }
        }
        silk += silkWidths.map { key, code in "%ADD\(code)C,\(String(format: "%.3f", Double(key)/1000))*%" }.sorted()
        silk += silkCommands
        try write(silk, "Legend-Top.gbr")
        var holes: [(PCBPoint, Double)] = board.vias.map { ($0.point, $0.drill) }
        for f in board.footprints where f.placed {
            for pad in f.pads {
                if let drill = pad.drill, drill > 0 { holes.append((f.world(pad.position), drill)) }
            }
        }
        let sizes = Array(Set(holes.map { Int(($0.1 * 1000).rounded()) })).sorted()
        var drill = ["M48", "METRIC,TZ"]
        for (i, size) in sizes.enumerated() { drill.append("T\(i+1)C\(String(format: "%.3f", Double(size)/1000))") }
        drill += ["%", "G90"]
        for (i, size) in sizes.enumerated() {
            drill.append("T\(i+1)")
            for (point, diameter) in holes where Int((diameter*1000).rounded()) == size {
                drill.append(String(format: "X%.3fY%.3f", point.x, board.height-point.y))
            }
        }
        drill.append("M30")
        try (drill + [""]).joined(separator: "\n")
            .write(to: directory.appendingPathComponent("Plated-drill.drl"), atomically: true, encoding: .utf8)
        let mechanical = board.footprints.filter(\.placed).flatMap { f in
            (f.holes ?? []).filter(\.drillOnBoard).map { (f.world($0.position), $0.diameter) }
        }
        if !mechanical.isEmpty {
            let sizes = Array(Set(mechanical.map { Int(($0.1*1000).rounded()) })).sorted()
            var lines = ["M48", "METRIC,TZ"]
            for (i,size) in sizes.enumerated() { lines.append("T\(i+1)C\(String(format: "%.3f", Double(size)/1000))") }
            lines += ["%", "G90"]
            for (i,size) in sizes.enumerated() {
                lines.append("T\(i+1)")
                for (p,d) in mechanical where Int((d*1000).rounded()) == size {
                    lines.append(String(format: "X%.3fY%.3f", p.x, board.height-p.y))
                }
            }
            lines.append("M30")
            try (lines + [""]).joined(separator: "\n")
                .write(to: directory.appendingPathComponent("Nonplated-drill.drl"), atomically: true, encoding: .utf8)
        }
        try """
        CircuitMaker fabrication output
        Units: millimeters. Origin: lower left.
        Layers: two copper layers, two solder mask layers, top reference legend, rectangular outline, plated drill.
        Nonplated drill is included when mounting holes are enabled.
        Vias are tented. Solder paste is not included. Check legend placement against mask openings.
        Verify all footprints, drill sizes, clearances and fabrication requirements in a Gerber viewer before ordering.
        """.write(to: directory.appendingPathComponent("README.txt"), atomically: true, encoding: .utf8)
    }
}

enum PCBMarkings {
    // A small single-stroke font for reference designators.
    private static let segments: [Character: (PCBPoint, PCBPoint)] = [
        "a": (PCBPoint(0,0),PCBPoint(1,0)), "b": (PCBPoint(1,0),PCBPoint(1,1)),
        "c": (PCBPoint(1,1),PCBPoint(1,2)), "d": (PCBPoint(0,2),PCBPoint(1,2)),
        "e": (PCBPoint(0,1),PCBPoint(0,2)), "f": (PCBPoint(0,0),PCBPoint(0,1)),
        "g": (PCBPoint(0,1),PCBPoint(1,1)), "h": (PCBPoint(0,0),PCBPoint(1,2)),
        "i": (PCBPoint(1,0),PCBPoint(0,2)), "j": (PCBPoint(0.5,0),PCBPoint(0.5,2))
    ]
    private static let glyphs: [Character: String] = [
        "0":"abcdef", "1":"bc", "2":"abged", "3":"abgcd", "4":"fgbc",
        "5":"afgcd", "6":"afgecd", "7":"abc", "8":"abcdefg", "9":"abfgcd",
        "A":"abcefg", "B":"fegcd", "C":"afed", "D":"abcdef", "E":"afged",
        "F":"afge", "G":"afedcg", "H":"fegbc", "I":"adj", "J":"bcde",
        "K":"feig", "L":"fed", "M":"febhi", "N":"febh", "O":"abcdef",
        "P":"abfge", "Q":"abcdefh", "R":"abfgeh", "S":"afgcd", "T":"aj",
        "U":"febcd", "V":"fi", "W":"febci", "X":"hi", "Y":"jig", "Z":"aid"
    ]
    static func strokes(_ ref: String, footprint: PCBFootprint, boardHeight: Double) -> [(PCBPoint, PCBPoint)] {
        let pads = footprint.pads
        let minY = pads.map { footprint.world($0.position).y - max($0.width,$0.height)/2 }.min() ?? footprint.y
        let maxY = pads.map { footprint.world($0.position).y + max($0.width,$0.height)/2 }.max() ?? footprint.y
        let y = minY >= 2.2 ? minY - 1.9 : min(boardHeight - 1.5, maxY + 0.5)
        return strokes(ref, center: PCBPoint(footprint.x,y+0.7))
    }
    static func strokes(_ text: String, center: PCBPoint) -> [(PCBPoint, PCBPoint)] {
        let characters = Array(text.uppercased()), width = Double(characters.count)*0.95
        let x = center.x - width/2, y = center.y - 0.7
        var result: [(PCBPoint, PCBPoint)] = []
        for (i, character) in characters.enumerated() {
            func point(_ p: PCBPoint) -> PCBPoint { PCBPoint(x + Double(i)*0.95 + p.x*0.7, y + p.y*0.7) }
            for key in glyphs[character] ?? "" {
                if let (a,b) = segments[key] { result.append((point(a),point(b))) }
            }
        }
        return result
    }
}
