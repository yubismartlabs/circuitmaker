import Foundation
import Combine
import CryptoKit
import CZlib

enum ComponentError: LocalizedError {
    case invalid(String)
    var errorDescription: String? { if case let .invalid(message) = self { return message }; return nil }
}

struct GraphicPoint: Codable, Equatable {
    var x: Double
    var y: Double
    var cg: CGPoint { CGPoint(x: x, y: y) }
}
struct SymbolGraphic: Codable, Equatable {
    var type: String
    var points: [GraphicPoint]
    var text: String? = nil
}
struct ComponentPin: Codable, Equatable {
    var number: String
    var name: String
    var electrical: String
    var symbol: GraphicPoint
    var angle: Double
    var length: Double
    var breadboard: GraphicPoint
}
struct ComponentPad: Codable, Equatable {
    var number: String
    var position: GraphicPoint
    var width: Double
    var height: Double
    var angle: Double
    var shape: String
    var drill: Double? = nil
    var type: String? = nil
}
struct FootprintGraphic: Codable, Equatable {
    var type: String
    var layer: String
    var points: [GraphicPoint]
    var width: Double
    var text: String? = nil
}
struct ComponentHole: Codable, Equatable {
    var position: GraphicPoint
    var diameter: Double
}
struct ComponentReference: Codable, Equatable {
    var id: String
    var version: String
    var hash: String
    var name: String? = nil
}
struct SpiceBinding: Codable, Equatable {
    var source: String
    var subcircuit: String
    // Subcircuit terminal names mapped to component pin numbers.
    var terminals: [String: String]
}
struct ComponentDefinition: Codable, Equatable, Identifiable {
    var formatVersion = 1
    var id: String
    var version: String
    var name: String
    var author: String
    var source: String
    var license: String
    var pins: [ComponentPin]
    var graphics: [SymbolGraphic]
    var pads: [ComponentPad]
    var script: String
    var spice: SpiceBinding?
    var footprintGraphics: [FootprintGraphic]? = nil
    var holes: [ComponentHole]? = nil
    var reference: ComponentReference {
        ComponentReference(id: id, version: version, hash: (try? digest()) ?? "", name: name)
    }
    func digest() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(self)).map { String(format: "%02x", $0) }.joined()
    }
    func validate() throws {
        guard formatVersion == 1, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 120, UUID(uuidString: id) != nil,
              version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              !pins.isEmpty, pins.count <= 256,
              Set(pins.map(\.number)).count == pins.count,
              pins.allSatisfy({ !$0.number.isEmpty && $0.number.count <= 32 }),
              graphics.count <= 5000, pads.count <= 1024, (footprintGraphics?.count ?? 0) <= 5000,
              script.utf8.count <= 128_000 else {
            throw ComponentError.invalid("Invalid component name, version, pins, or graphics.")
        }
        let coordinates = pins.flatMap { [$0.symbol, $0.breadboard] } + graphics.flatMap(\.points) +
            pads.map(\.position) + (footprintGraphics ?? []).flatMap(\.points) + (holes ?? []).map(\.position)
        guard coordinates.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 100_000 && abs($0.y) < 100_000 }),
              pins.allSatisfy({ $0.angle.isFinite && $0.length.isFinite && $0.length >= 0 }),
              pads.allSatisfy({ $0.width.isFinite && $0.height.isFinite && $0.width > 0 && $0.height > 0 && $0.angle.isFinite }),
              (holes ?? []).allSatisfy({ $0.diameter.isFinite && $0.diameter > 0 && $0.diameter < 100 }) else {
            throw ComponentError.invalid("Invalid component geometry.")
        }
        if let spice {
            try SpiceWorker.validate(spice, pins: Set(pins.map(\.number)))
        }
    }
}

// Bounded S-expression reader for KiCad library files.
indirect enum SExpression {
    case atom(String), list([SExpression])
    var value: String { if case let .atom(s) = self { return s }; return "" }
    var items: [SExpression] { if case let .list(a) = self { return a }; return [] }
    var tag: String { items.first?.value ?? "" }
    func children(_ tag: String) -> [SExpression] { items.filter { $0.tag == tag } }
    func child(_ tag: String) -> SExpression? { children(tag).first }
    func arg(_ index: Int) -> String { items.indices.contains(index) ? items[index].value : "" }
    static func parse(_ text: String) throws -> SExpression {
        guard text.utf8.count <= 12_000_000 else { throw ComponentError.invalid("KiCad file is too large.") }
        let chars = Array(text.unicodeScalars)
        var i = 0, count = 0
        func skip() {
            while i < chars.count {
                if CharacterSet.whitespacesAndNewlines.contains(chars[i]) { i += 1 }
                else if chars[i] == ";" { while i < chars.count && chars[i] != "\n" { i += 1 } }
                else { break }
            }
        }
        func read(_ depth: Int) throws -> SExpression {
            skip(); count += 1
            guard depth < 80, count < 1_000_000, i < chars.count else { throw ComponentError.invalid("Invalid or excessively nested KiCad file.") }
            if chars[i] == "(" {
                i += 1; var values: [SExpression] = []
                while true {
                    skip()
                    guard i < chars.count else { throw ComponentError.invalid("Unclosed KiCad expression.") }
                    if chars[i] == ")" { i += 1; return .list(values) }
                    values.append(try read(depth + 1))
                }
            }
            if chars[i] == "\"" {
                i += 1; var result = ""
                while i < chars.count {
                    let c = chars[i]; i += 1
                    if c == "\"" { return .atom(result) }
                    if c == "\\", i < chars.count {
                        let escaped = chars[i]; i += 1
                        result.unicodeScalars.append(escaped == "n" ? "\n" : escaped)
                    } else { result.unicodeScalars.append(c) }
                }
                throw ComponentError.invalid("Unclosed quoted string.")
            }
            let start = i
            while i < chars.count && !CharacterSet.whitespacesAndNewlines.contains(chars[i]) && chars[i] != "(" && chars[i] != ")" { i += 1 }
            guard i > start else { throw ComponentError.invalid("Unexpected KiCad token.") }
            return .atom(String(String.UnicodeScalarView(chars[start..<i])))
        }
        let result = try read(0); skip()
        guard i == chars.count else { throw ComponentError.invalid("Unexpected data after KiCad expression.") }
        return result
    }
}

// Reads stored and deflated ZIP entries without extracting paths to disk.
enum ComponentZIP {
    static func files(_ data: Data) throws -> [String: Data] {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { Int(b[i]) | Int(b[i+1]) << 8 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i+2) << 16 }
        guard b.count >= 22, b.count <= 32_000_000 else { throw ComponentError.invalid("ZIP size is invalid.") }
        var end: Int?
        for i in stride(from: b.count - 22, through: max(0, b.count - 65557), by: -1) {
            if u32(i) == 0x06054b50 && i + 22 + u16(i+20) == b.count { end = i; break }
        }
        guard let end, u16(end+4) == 0, u16(end+6) == 0, u16(end+8) == u16(end+10),
              u16(end+10) <= 1024 else { throw ComponentError.invalid("Unsupported ZIP archive.") }
        var cursor = u32(end+16), total = 0, result: [String: Data] = [:]
        for _ in 0..<u16(end+10) {
            guard cursor >= 0, cursor + 46 <= end, u32(cursor) == 0x02014b50 else { throw ComponentError.invalid("Invalid ZIP directory.") }
            let flags = u16(cursor+8), method = u16(cursor+10), crc = u32(cursor+16)
            let compressed = u32(cursor+20), size = u32(cursor+24), n = u16(cursor+28)
            let extra = u16(cursor+30), comment = u16(cursor+32), attributes = u32(cursor+38), offset = u32(cursor+42)
            guard cursor + 46 + n + extra + comment <= end,
                  let name = String(bytes: b[(cursor+46)..<(cursor+46+n)], encoding: .utf8),
                  !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"),
                  !name.split(separator: "/").contains(".."), ((attributes >> 16) & 0xf000) != 0xa000,
                  flags & 1 == 0, [0, 8].contains(method), size <= 12_000_000 else {
                throw ComponentError.invalid("Unsafe or unsupported ZIP entry.")
            }
            cursor += 46 + n + extra + comment
            if name.hasSuffix("/") { continue }
            total += size
            guard total <= 32_000_000, result[name] == nil, offset + 30 <= b.count, u32(offset) == 0x04034b50 else {
                throw ComponentError.invalid("Invalid ZIP entry size or duplicate path.")
            }
            let start = offset + 30 + u16(offset+26) + u16(offset+28)
            guard start + compressed <= b.count else { throw ComponentError.invalid("Truncated ZIP entry.") }
            let input = Array(b[start..<(start+compressed)])
            var output: [UInt8]
            if method == 0 {
                guard compressed == size else { throw ComponentError.invalid("Invalid stored ZIP entry.") }
                output = input
            } else {
                output = [UInt8](repeating: 0, count: max(1, size))
                var stream = z_stream()
                let status = input.withUnsafeBytes { src in
                    output.withUnsafeMutableBytes { dst -> Int32 in
                        stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: Bytef.self).baseAddress)
                        stream.avail_in = uInt(input.count)
                        stream.next_out = dst.bindMemory(to: Bytef.self).baseAddress
                        stream.avail_out = uInt(dst.count)
                        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { return Z_DATA_ERROR }
                        defer { inflateEnd(&stream) }
                        let status = inflate(&stream, Z_FINISH)
                        return status == Z_STREAM_END && Int(stream.total_out) == size ? Z_OK : Z_DATA_ERROR
                    }
                }
                guard status == Z_OK else { throw ComponentError.invalid("Cannot decompress ZIP entry.") }
                output = Array(output.prefix(size))
            }
            let actual = output.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
            guard Int(actual) == crc else { throw ComponentError.invalid("ZIP checksum mismatch.") }
            result[name] = Data(output)
        }
        return result
    }
}

enum KiCadImporter {
    private static func number(_ s: String, _ fallback: Double = 0) -> Double {
        guard let n = Double(s), n.isFinite, abs(n) < 100_000 else { return fallback }
        return n
    }
    private static func point(_ node: SExpression?, flip: Bool = false) -> GraphicPoint {
        GraphicPoint(x: number(node?.arg(1) ?? ""), y: number(node?.arg(2) ?? "") * (flip ? -1 : 1))
    }
    private static func footprintGraphics(_ footprint: SExpression) -> [FootprintGraphic] {
        footprint.items.compactMap { item in
            guard ["fp_line", "fp_rect", "fp_circle", "fp_arc", "fp_poly", "fp_text", "property"].contains(item.tag),
                  let layer = item.child("layer")?.arg(1),
                  ["F.SilkS", "F.Fab", "F.CrtYd"].contains(layer) else { return nil }
            let width = number(item.child("stroke")?.child("width")?.arg(1) ?? item.child("width")?.arg(1) ?? "", 0.12)
            let stroke = max(0.05, min(1, width))
            switch item.tag {
            case "fp_line", "fp_rect":
                return FootprintGraphic(type: item.tag == "fp_line" ? "line" : "rect", layer: layer,
                    points: [point(item.child("start")), point(item.child("end"))], width: stroke)
            case "fp_circle":
                return FootprintGraphic(type: "circle", layer: layer,
                    points: [point(item.child("center")), point(item.child("end"))], width: stroke)
            case "fp_arc":
                return FootprintGraphic(type: "arc", layer: layer,
                    points: ["start", "mid", "end"].map { point(item.child($0)) }, width: stroke)
            case "fp_poly":
                let pts = item.child("pts")?.children("xy").map { point($0) } ?? []
                return pts.count >= 3 ? FootprintGraphic(type: "polygon", layer: layer, points: pts, width: stroke) : nil
            default:
                let name = item.arg(1).lowercased()
                let type = name == "reference" || name == "ref**" || item.arg(2) == "%R" || item.arg(2).hasSuffix("REFERENCE}") ? "reference" :
                    name == "value" || name == "val**" ? "value" : "text"
                let text = item.arg(2)
                guard !text.isEmpty, item.child("hide") == nil else { return nil }
                return FootprintGraphic(type: type, layer: layer, points: [point(item.child("at"))],
                                        width: stroke, text: text)
            }
        }
    }
    private static func footprintHoles(_ footprint: SExpression) -> [ComponentHole] {
        footprint.children("pad").compactMap { pad in
            guard pad.arg(2) == "np_thru_hole",
                  let drill = Double(pad.child("drill")?.arg(1) ?? ""), drill > 0 else { return nil }
            return ComponentHole(position: point(pad.child("at")), diameter: drill)
        }
    }
    static func importFile(_ url: URL) throws -> [ComponentDefinition] {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 32_000_000 else { throw ComponentError.invalid("Import exceeds 32 MB.") }
        let data = try Data(contentsOf: url)
        let files: [String: Data]
        if url.pathExtension.lowercased() == "zip" { files = try ComponentZIP.files(data) }
        else { files = [url.lastPathComponent: data] }
        return try parse(files, source: url.lastPathComponent)
    }
    static func importFiles(_ urls: [URL]) throws -> [ComponentDefinition] {
        if urls.count == 1 { return try importFile(urls[0]) }
        var files: [String: Data] = [:]
        for url in urls {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 12_000_000, files[url.lastPathComponent] == nil,
                  ["kicad_sym", "kicad_mod"].contains(url.pathExtension.lowercased()) else {
                throw ComponentError.invalid("Choose unique KiCad symbol and footprint files.")
            }
            files[url.lastPathComponent] = try Data(contentsOf: url)
        }
        return try parse(files, source: urls.map(\.lastPathComponent).joined(separator: ", "))
    }
    static func parse(_ files: [String: Data], source: String) throws -> [ComponentDefinition] {
        var symbols: [SExpression] = [], footprints: [String: SExpression] = [:]
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            let url = URL(fileURLWithPath: path)
            guard ["kicad_sym", "kicad_mod"].contains(url.pathExtension.lowercased()) else { continue }
            guard let text = String(data: data, encoding: .utf8) else { throw ComponentError.invalid("KiCad files must be UTF-8.") }
            let root = try SExpression.parse(text)
            if root.tag == "kicad_symbol_lib" { symbols += root.children("symbol") }
            else if root.tag == "footprint" || root.tag == "module" { footprints[url.deletingPathExtension().lastPathComponent] = root }
        }
        if symbols.isEmpty, !footprints.isEmpty {
            return try footprints.sorted(by: { $0.key < $1.key }).map { name, footprint in
                let pads: [ComponentPad] = footprint.children("pad").compactMap { pad in
                    guard !pad.arg(1).isEmpty, pad.arg(2) != "np_thru_hole" else { return nil }
                    let at = pad.child("at"), size = pad.child("size")
                    let w = number(size?.arg(1) ?? ""), h = number(size?.arg(2) ?? "")
                    guard !pad.arg(1).isEmpty, w > 0, h > 0 else { return nil }
                    return ComponentPad(number: pad.arg(1), position: point(at), width: w, height: h,
                                        angle: number(at?.arg(3) ?? ""), shape: pad.arg(3),
                                        drill: Double(pad.child("drill")?.arg(1) ?? ""), type: pad.arg(2))
                }
                let numbers = Array(Set(pads.map(\.number))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                guard !numbers.isEmpty else { throw ComponentError.invalid("Footprint has no numbered pads.") }
                let half = (numbers.count + 1) / 2
                let pins = numbers.enumerated().map { i, n in
                    let left = i < half, row = left ? i : i-half
                    return ComponentPin(number: n, name: n, electrical: "passive",
                        symbol: GraphicPoint(x: left ? -7.62 : 7.62, y: Double(row)*2.54),
                        angle: left ? 0 : 180, length: 2.54,
                        breadboard: GraphicPoint(x: left ? 0 : 7.62, y: Double(row)*2.54))
                }
                let bottom = Double(max(1, half-1))*2.54 + 1.27
                return ComponentDefinition(id: UUID().uuidString, version: "1.0.0", name: name,
                    author: "", source: source, license: "", pins: pins,
                    graphics: [SymbolGraphic(type: "rect", points: [GraphicPoint(x: -5.08, y: -1.27),
                                                                  GraphicPoint(x: 5.08, y: bottom)])],
                    pads: pads, script: "", spice: nil, footprintGraphics: footprintGraphics(footprint),
                    holes: footprintHoles(footprint))
            }
        }
        guard !symbols.isEmpty else { throw ComponentError.invalid("The export must contain a KiCad symbol or footprint.") }
        guard symbols.count <= 256 else { throw ComponentError.invalid("Import at most 256 symbols at a time.") }
        var byName: [String: SExpression] = [:]
        for symbol in symbols { byName[symbol.arg(1)] = symbol }
        func contents(_ symbol: SExpression, seen: Set<String> = []) throws -> [SExpression] {
            let name = symbol.arg(1)
            guard !seen.contains(name), seen.count < 32 else { throw ComponentError.invalid("Circular symbol inheritance.") }
            if let parentName = symbol.child("extends")?.arg(1) {
                guard let parent = byName[parentName] else { throw ComponentError.invalid("Missing parent symbol \(parentName).") }
                return try contents(parent, seen: seen.union([name])) + symbol.children("symbol")
            }
            return symbol.children("symbol")
        }
        func inheritedProperties(_ symbol: SExpression, seen: Set<String> = []) -> [String: String] {
            let name = symbol.arg(1)
            guard !seen.contains(name), seen.count < 32 else { return [:] }
            var result: [String: String] = [:]
            if let parentName = symbol.child("extends")?.arg(1), let parent = byName[parentName] {
                result = inheritedProperties(parent, seen: seen.union([name]))
            }
            for property in symbol.children("property") { result[property.arg(1)] = property.arg(2) }
            return result
        }
        return try symbols.map { symbol in
            let name = symbol.arg(1)
            let units = try contents(symbol)
            var pins: [ComponentPin] = [], graphics: [SymbolGraphic] = []
            for unit in units {
                for item in unit.items {
                    switch item.tag {
                    case "pin":
                        let p = point(item.child("at"), flip: true)
                        let pinNumber = item.child("number")?.arg(1) ?? ""
                        guard !pinNumber.isEmpty else { continue }
                        let pinName = item.child("name")?.arg(1) ?? pinNumber
                        let angle = number(item.child("at")?.arg(3) ?? "")
                        let length = number(item.child("length")?.arg(1) ?? "", 2.54)
                        if let index = pins.firstIndex(where: { $0.number == pinNumber }) {
                            // Alternate units may repeat common pins.
                            if pins[index].name == "~" { pins[index].name = pinName }
                        } else {
                            pins.append(ComponentPin(number: pinNumber, name: pinName, electrical: item.arg(1),
                                                     symbol: p, angle: angle, length: length,
                                                     breadboard: GraphicPoint(x: 0, y: 0)))
                        }
                    case "rectangle":
                        graphics.append(SymbolGraphic(type: "rect", points: [point(item.child("start"), flip: true), point(item.child("end"), flip: true)]))
                    case "circle":
                        let c = point(item.child("center"), flip: true)
                        let r = number(item.child("radius")?.arg(1) ?? "")
                        graphics.append(SymbolGraphic(type: "ellipse", points: [GraphicPoint(x: c.x-r, y: c.y-r), GraphicPoint(x: c.x+r, y: c.y+r)]))
                    case "polyline", "bezier":
                        let pts = item.child("pts")?.children("xy").map { point($0, flip: true) } ?? []
                        graphics.append(SymbolGraphic(type: "poly", points: pts))
                    case "arc":
                        graphics.append(SymbolGraphic(type: "arc", points: ["start","mid","end"].map { point(item.child($0), flip: true) }))
                    case "text":
                        graphics.append(SymbolGraphic(type: "text", points: [point(item.child("at"), flip: true)], text: item.arg(1)))
                    default: break
                    }
                }
            }
            guard !pins.isEmpty else { throw ComponentError.invalid("Symbol \(name) has no supported pins.") }
            // Generic, editable two-row DIP layout, in millimeters.
            let half = (pins.count + 1) / 2
            for i in pins.indices {
                let left = i < half
                pins[i].breadboard = GraphicPoint(x: left ? 0 : 7.62, y: Double(left ? i : i-half) * 2.54)
            }
            let properties = inheritedProperties(symbol)
            let footprintName = properties["Footprint"]?.split(separator: ":").last.map(String.init)
            let footprint = footprintName.flatMap { footprints[$0] } ?? (footprints.count == 1 ? footprints.values.first : nil)
            let pads: [ComponentPad] = (footprint?.children("pad") ?? []).compactMap { pad in
                guard !pad.arg(1).isEmpty, pad.arg(2) != "np_thru_hole" else { return nil }
                let size = pad.child("size"), at = pad.child("at")
                let w = number(size?.arg(1) ?? ""), h = number(size?.arg(2) ?? "")
                guard w > 0, h > 0 else { return nil }
                return ComponentPad(number: pad.arg(1), position: point(at), width: w, height: h,
                                    angle: number(at?.arg(3) ?? ""), shape: pad.arg(3),
                                    drill: Double(pad.child("drill")?.arg(1) ?? ""), type: pad.arg(2))
            }
            let description = properties["ki_description"]
            let attribution = [source, properties["Datasheet"], description].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            return ComponentDefinition(id: UUID().uuidString, version: "1.0.0", name: name,
                                       author: "", source: attribution,
                                       license: "", pins: pins, graphics: graphics, pads: pads,
                                       script: "", spice: nil, footprintGraphics: footprint.map(footprintGraphics),
                                       holes: footprint.map(footprintHoles))
        }
    }
}

final class ComponentLibrary: ObservableObject {
    @Published private(set) var definitions: [ComponentDefinition] = []
    private let root: URL
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CircuitMaker/Components", isDirectory: true)
        reload()
    }
    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        definitions = files.filter { $0.pathExtension == "circuitmakercomponent" }.compactMap { url in
            guard let data = try? Data(contentsOf: url), data.count <= 16_000_000,
                  let def = try? JSONDecoder().decode(ComponentDefinition.self, from: data),
                  (try? def.validate()) != nil, url.deletingPathExtension().lastPathComponent == def.reference.hash else { return nil }
            return def
        }.sorted { ($0.name, $0.version) < ($1.name, $1.version) }
    }
    func resolve(_ ref: ComponentReference) -> ComponentDefinition? {
        definitions.first { $0.reference == ref }
    }
    func publish(_ def: ComponentDefinition) throws {
        try def.validate()
        if let existing = definitions.first(where: { $0.id == def.id && $0.version == def.version }) {
            guard existing.reference == def.reference else {
                throw ComponentError.invalid("This version already exists. Increase the version before publishing changes.")
            }
            return
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(def).write(to: root.appendingPathComponent(def.reference.hash + ".circuitmakercomponent"), options: .atomic)
        reload()
    }
    func importPackage(_ url: URL) throws -> ComponentDefinition {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= 16_000_000 else { throw ComponentError.invalid("Component package is too large.") }
        let def = try JSONDecoder().decode(ComponentDefinition.self, from: Data(contentsOf: url))
        try publish(def)
        return def
    }
    func export(_ def: ComponentDefinition, to url: URL) throws {
        try def.validate()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(def).write(to: url, options: .atomic)
    }
}
