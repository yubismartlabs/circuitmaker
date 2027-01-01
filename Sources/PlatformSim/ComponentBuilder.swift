import SwiftUI
import JavaScriptCore

struct CustomPartDrawing: View {
    let part: Part
    var body: some View {
        if let def = part.definition {
            ZStack {
                if !part.schematic {
                    Canvas { ctx, size in
                        let points = def.pins.map { part.customPoint($0.breadboard) }
                        guard let first = points.first else { return }
                        let bounds = points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                            $0.union(CGRect(origin: $1, size: .zero))
                        }.insetBy(dx: -7, dy: -7)
                        ctx.fill(Path(roundedRect: bounds, cornerRadius: 4), with: .color(Color(nsColor: .darkGray)))
                        for pin in def.pins {
                            let p = part.customPoint(pin.breadboard)
                            ctx.fill(Path(ellipseIn: CGRect(x: p.x-2, y: p.y-2, width: 4, height: 4)), with: .color(.orange))
                        }
                        ctx.draw(Text(def.name).font(.system(size: 9, weight: .semibold)),
                                 at: CGPoint(x: size.width/2, y: min(size.height-6, bounds.maxY+10)))
                    }
                }
                Canvas { ctx, _ in
                    guard part.schematic else { return }
                    func p(_ point: GraphicPoint) -> CGPoint { part.customPoint(point) }
                    for graphic in def.graphics {
                        let pts = graphic.points.map(p)
                        guard let first = pts.first else { continue }
                        var path = Path()
                        if (graphic.type == "rect" || graphic.type == "ellipse"), pts.count >= 2 {
                            let rect = CGRect(x: min(first.x, pts[1].x), y: min(first.y, pts[1].y),
                                              width: abs(first.x-pts[1].x), height: abs(first.y-pts[1].y))
                            path = graphic.type == "rect" ? Path(rect) : Path(ellipseIn: rect)
                        } else if graphic.type == "text" {
                            ctx.draw(Text(graphic.text ?? "").font(.system(size: 10)), at: first)
                        } else if graphic.type == "arc", pts.count >= 3 {
                            path.move(to: first)
                            let control = CGPoint(x: 2*pts[1].x - (first.x+pts[2].x)/2,
                                                  y: 2*pts[1].y - (first.y+pts[2].y)/2)
                            path.addQuadCurve(to: pts[2], control: control)
                        } else {
                            path.move(to: first)
                            for point in pts.dropFirst() { path.addLine(to: point) }
                        }
                        ctx.stroke(path, with: .color(.primary), lineWidth: 1.5)
                    }
                    for pin in def.pins {
                        let a = pin.angle * .pi / 180
                        let end = GraphicPoint(x: pin.symbol.x + cos(a)*pin.length, y: pin.symbol.y - sin(a)*pin.length)
                        let start = p(pin.symbol), inside = p(end)
                        var line = Path(); line.move(to: start); line.addLine(to: inside)
                        ctx.stroke(line, with: .color(.primary), lineWidth: 1.4)
                        let label = CGPoint(x: inside.x + (inside.x-start.x)*0.35, y: inside.y + (inside.y-start.y)*0.35)
                        ctx.draw(Text(pin.name == "~" ? pin.number : pin.name).font(.system(size: 8)), at: label)
                    }
                }
            }
        }
    }
}

struct BuiltinSchematic: View {
    let part: Part
    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width/2, y: size.height/2)
            func line(_ a: CGPoint, _ b: CGPoint) {
                var path = Path(); path.move(to: a); path.addLine(to: b)
                ctx.stroke(path, with: .color(.primary), lineWidth: 1.5)
            }
            func stroke(_ path: Path) { ctx.stroke(path, with: .color(.primary), lineWidth: 1.6) }
            if part.kind == .breadboard { return }
            for pin in part.pins {
                if let point = part.localPin(pin) {
                    let end = CGPoint(x: point.x < center.x ? center.x-14 : center.x+14, y: point.y)
                    line(point, end)
                }
            }
            if part.kind == .resistor {
                stroke(Path(CGRect(x: center.x-14, y: center.y-6, width: 28, height: 12)))
            } else if part.kind == .led || part.kind == .rgb {
                var triangle = Path()
                triangle.move(to: CGPoint(x: center.x-8, y: center.y-9))
                triangle.addLine(to: CGPoint(x: center.x-8, y: center.y+9))
                triangle.addLine(to: CGPoint(x: center.x+7, y: center.y))
                triangle.closeSubpath(); stroke(triangle)
                line(CGPoint(x: center.x+8, y: center.y-10), CGPoint(x: center.x+8, y: center.y+10))
                line(CGPoint(x: center.x, y: center.y-12), CGPoint(x: center.x+7, y: center.y-19))
            } else if part.kind == .button {
                line(CGPoint(x: center.x-14, y: center.y), CGPoint(x: center.x-5, y: center.y))
                line(CGPoint(x: center.x-5, y: center.y), CGPoint(x: center.x+13, y: center.y-8))
            } else {
                stroke(Path(CGRect(x: center.x-14, y: 2, width: 28, height: size.height-4)))
                ctx.draw(Text(part.kind.title).font(.system(size: 8, weight: .medium)), at: center)
            }
        }
    }
}

enum BehaviorTemplates {
    static let pin = """
    function onEvent(state, event, context) {
      if (event.type === "init") {
        context.highZ("1");
      }
      if (event.type === "pin" && event.pin === "1") {
        state.voltage = event.voltage;
      }
    }
    """
    static let i2c = """
    function onEvent(state, event, context) {
      if (event.type === "init") {
        state.registers = [0, 0];
        context.i2c(0x48, {sda: "1", scl: "2"});
      }
      if (event.type === "i2c" && event.address === 0x48) {
        if (event.operation === "write") {
          state.registers[0] = event.data;
          return { ack: true };
        }
        if (event.operation === "read") {
          return { ack: true, data: state.registers[0] };
        }
        return { ack: true };
      }
    }
    """
    static let spi = """
    function onEvent(state, event, context) {
      if (event.type === "init") {
        context.spi({mosi: "1", miso: "2", sck: "3", cs: "4"});
      }
      if (event.type === "spi") {
        return { data: event.data ^ 0xff };
      }
    }
    """
}

struct ComponentBuilder: View {
    @ObservedObject var model: Workspace
    @State var definition: ComponentDefinition
    @State private var tab = "Graphics"
    @State private var preview = "Schematic"
    @State private var message = ""
    @State private var template = "Pins"
    @State private var spiceText = ""
    @State private var spiceName = ""
    @State private var terminalMap = ""
    @Environment(\.dismiss) private var dismiss

    init(model: Workspace, definition: ComponentDefinition) {
        self.model = model
        _definition = State(initialValue: definition)
        _spiceText = State(initialValue: definition.spice?.source ?? "")
        _spiceName = State(initialValue: definition.spice?.subcircuit ?? "")
        _terminalMap = State(initialValue: (definition.spice?.terminals ?? [:]).sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }.joined(separator: "\n"))
    }
    private var previewPart: Part {
        var part = Part(.custom, x: 0, y: 0)
        part.definition = definition; part.schematic = preview == "Schematic"
        return part
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Component Builder").font(.title2.bold())
                Spacer()
                Button("Import KiCad…") {
                    if let imported = model.importCAD() {
                        definition = imported; spiceText = ""; spiceName = ""; terminalMap = ""
                        message = "Imported \(imported.name)."
                    }
                }
            }
            Picker("Editor", selection: $tab) {
                ForEach(["Graphics", "Pin mapping", "Behavior", "Details"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            Group {
                switch tab {
                case "Graphics": graphics
                case "Pin mapping": mapping
                case "Behavior": behavior
                default: details
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            HStack {
                Button("Validate") { validate(publish: false) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Publish to Library") { validate(publish: true) }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 760, height: 620)
    }
    private var graphics: some View {
        VStack {
            Picker("Preview", selection: $preview) {
                ForEach(["Schematic", "Breadboard", "PCB footprint"], id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.segmented)
            if preview == "PCB footprint" {
                FootprintPreview(pads: definition.pads)
            } else {
                PartDrawing(part: previewPart, level: 0, levels: [:])
                    .scaleEffect(1.5).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Text("Symbol graphics").font(.headline)
                Spacer()
                Menu("Add shape") {
                    ForEach(["rect", "ellipse", "poly", "arc", "text"], id: \.self) { type in
                        Button(type.capitalized) {
                            let points = [GraphicPoint(x: -3, y: -3), GraphicPoint(x: 3, y: 3)]
                            let p = type == "arc" ? points + [GraphicPoint(x: 3, y: -3)] : points
                            definition.graphics.append(SymbolGraphic(type: type, points: type == "text" ? [points[0]] : p, text: type == "text" ? "Text" : nil))
                            preview = "Schematic"
                        }
                    }
                }
            }
            ScrollView {
                ForEach(definition.graphics.indices, id: \.self) { i in
                    HStack {
                        Text(definition.graphics[i].type).frame(width: 60, alignment: .leading)
                        TextField("Points x,y; x,y", text: Binding(get: {
                            definition.graphics[i].points.map { "\($0.x),\($0.y)" }.joined(separator: "; ")
                        }, set: { text in
                            let points = text.split(separator: ";").compactMap { pair -> GraphicPoint? in
                                let a = pair.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                                return a.count == 2 ? GraphicPoint(x: a[0], y: a[1]) : nil
                            }
                            if !points.isEmpty { definition.graphics[i].points = points }
                        }))
                        if definition.graphics[i].type == "text" {
                            TextField("Text", text: Binding(get: { definition.graphics[i].text ?? "" }, set: { definition.graphics[i].text = $0 }))
                        }
                        Button { definition.graphics.remove(at: i) } label: { Image(systemName: "trash") }
                    }.textFieldStyle(.roundedBorder)
                }
            }.frame(height: 110)
        }
    }
    private var mapping: some View {
        VStack(alignment: .leading) {
            Text("Edit symbol and breadboard coordinates in millimeters. Pin numbers connect all views.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Number").frame(width: 65)
                Text("Name").frame(width: 95)
                Text("Symbol X / Y").frame(width: 115)
                Text("Breadboard X / Y").frame(width: 115)
                Spacer()
            }.font(.caption.bold())
            ScrollView {
                ForEach(definition.pins.indices, id: \.self) { i in
                    HStack {
                        TextField("No.", text: $definition.pins[i].number).frame(width: 65)
                        TextField("Name", text: $definition.pins[i].name).frame(width: 95)
                        TextField("X", value: $definition.pins[i].symbol.x, format: .number).frame(width: 55)
                        TextField("Y", value: $definition.pins[i].symbol.y, format: .number).frame(width: 55)
                        TextField("X", value: $definition.pins[i].breadboard.x, format: .number).frame(width: 55)
                        TextField("Y", value: $definition.pins[i].breadboard.y, format: .number).frame(width: 55)
                        TextField("Angle", value: $definition.pins[i].angle, format: .number).frame(width: 55)
                        TextField("Length", value: $definition.pins[i].length, format: .number).frame(width: 55)
                        Picker("Type", selection: $definition.pins[i].electrical) {
                            ForEach(["input", "output", "bidirectional", "tri_state", "passive", "power_in", "power_out", "no_connect"], id: \.self) {
                                Text($0).tag($0)
                            }
                        }.labelsHidden().frame(width: 100)
                        Button { definition.pins.remove(at: i) } label: { Image(systemName: "trash") }
                    }.textFieldStyle(.roundedBorder)
                }
            }
            Button("Add Pin") {
                let number = (1...999).map(String.init).first { n in !definition.pins.contains { $0.number == n } } ?? UUID().uuidString
                definition.pins.append(ComponentPin(number: number, name: "Pin " + number, electrical: "input",
                    symbol: GraphicPoint(x: -5, y: Double(definition.pins.count) * 2.54),
                    angle: 0, length: 2.54, breadboard: GraphicPoint(x: 0, y: Double(definition.pins.count) * 2.54)))
            }
        }
    }
    private var behavior: some View {
        VStack(alignment: .leading) {
            HStack {
                Picker("Template", selection: $template) {
                    ForEach(["Pins", "I²C", "SPI"], id: \.self) { Text($0).tag($0) }
                }.fixedSize()
                Button("Insert Template") {
                    definition.script = template == "Pins" ? BehaviorTemplates.pin : template == "I²C" ? BehaviorTemplates.i2c : BehaviorTemplates.spi
                }
                Spacer()
            }
            Text("JavaScript onEvent(state, event, context)").font(.caption.bold())
            TextEditor(text: $definition.script).font(.system(.body, design: .monospaced))
                .border(.secondary.opacity(0.3))
            Text("Events are init, pin, timer, i2c and spi. Context provides drive(pin, volts), highZ(pin), readVoltage(pin), after(ms, token), i2c(address, pins) and spi(pins).")
                .font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("SPICE DC subcircuit") {
                VStack {
                    TextField("Subcircuit name", text: $spiceName)
                    TextEditor(text: $spiceText).font(.system(.body, design: .monospaced)).frame(height: 70)
                    Text("Map each subcircuit terminal to a pin, one terminal=pin per line.").font(.caption)
                    TextEditor(text: $terminalMap).font(.system(.body, design: .monospaced)).frame(height: 55)
                }
            }
        }
    }
    private var details: some View {
        Form {
            TextField("Name", text: $definition.name)
            TextField("Version", text: $definition.version)
            TextField("Author / attribution", text: $definition.author)
            TextField("Source URL or attribution", text: $definition.source)
            TextField("License", text: $definition.license)
            Text("Published versions are immutable. Increase the version to publish changes.")
                .font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped)
    }
    private func validate(publish: Bool) {
        do {
            var candidate = definition
            if spiceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { candidate.spice = nil }
            else {
                var mapping: [String: String] = [:]
                for line in terminalMap.split(separator: "\n") {
                    let pair = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard pair.count == 2, mapping[pair[0]] == nil else { throw ComponentError.invalid("Invalid SPICE terminal mapping.") }
                    mapping[pair[0]] = pair[1]
                }
                candidate.spice = SpiceBinding(source: spiceText, subcircuit: spiceName, terminals: mapping)
            }
            try candidate.validate()
            if !candidate.script.isEmpty {
                let ctx = JSContext()
                var error: String?
                ctx?.exceptionHandler = { _, exception in error = exception?.toString() }
                _ = ctx?.objectForKeyedSubscript("Function")?.construct(withArguments: [
                    candidate.script + "\n; return typeof onEvent === 'function';"
                ])
                if let error { throw ComponentError.invalid(error) }
                guard candidate.script.range(of: #"\bonEvent\s*\("#, options: .regularExpression) != nil else {
                    throw ComponentError.invalid("Define an onEvent(state, event, context) function.")
                }
            }
            if publish {
                try model.publishComponent(candidate); dismiss()
            } else { message = "Component definition is valid." }
        } catch { message = error.localizedDescription }
    }
}

struct FootprintPreview: View {
    let pads: [ComponentPad]
    var body: some View {
        GeometryReader { geometry in
            if pads.isEmpty { Text("No footprint was included in this export.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
            else {
                Canvas { ctx, size in
                    let minX = pads.map { $0.position.x - $0.width/2 }.min() ?? 0
                    let maxX = pads.map { $0.position.x + $0.width/2 }.max() ?? 1
                    let minY = pads.map { $0.position.y - $0.height/2 }.min() ?? 0
                    let maxY = pads.map { $0.position.y + $0.height/2 }.max() ?? 1
                    let scale = min((size.width-30)/max(1,maxX-minX), (size.height-30)/max(1,maxY-minY))
                    for pad in pads {
                        let x = size.width/2 + (pad.position.x-(minX+maxX)/2)*scale
                        let y = size.height/2 + (pad.position.y-(minY+maxY)/2)*scale
                        let rect = CGRect(x: -pad.width*scale/2, y: -pad.height*scale/2, width: pad.width*scale, height: pad.height*scale)
                        var local = ctx
                        local.translateBy(x: x, y: y); local.rotate(by: .degrees(-pad.angle))
                        local.fill(pad.shape == "circle" || pad.shape == "oval" ? Path(ellipseIn: rect) : Path(rect), with: .color(.orange))
                        local.draw(Text(pad.number).font(.system(size: 9)).foregroundStyle(.black), at: .zero)
                    }
                }
            }
        }.background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}
