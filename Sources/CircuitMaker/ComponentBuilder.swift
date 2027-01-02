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
    @State private var messageTone: PSDialogMessageTone = .neutral
    @State private var template = "Pins"
    @State private var spiceText = ""
    @State private var spiceName = ""
    @State private var terminalMap = ""
    @State private var showSpice = false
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
        VStack(spacing: 0) {
            PSDialogHeader(
                icon: "square.stack.3d.up",
                title: "Component Builder",
                subtitle: "Build a local component with symbol graphics, pin mapping, behavior, and metadata."
            ) {
                PSDialogButton(title: "Import KiCad…", icon: "square.and.arrow.down") {
                    if let imported = model.importCAD() {
                        definition = imported; spiceText = ""; spiceName = ""; terminalMap = ""
                        message = "Imported \(imported.name)."
                        messageTone = .success
                    }
                }
            }
            PSHairline()
            VStack(alignment: .leading, spacing: 12) {
                PSSegmented(options: [("Graphics", "Graphics"), ("Pin mapping", "Pin mapping"),
                                      ("Behavior", "Behavior"), ("Details", "Details")],
                            selection: $tab, height: 26, fontSize: 11.5)
                Group {
                    switch tab {
                    case "Graphics": graphics
                    case "Pin mapping": mapping
                    case "Behavior": behavior
                    default: details
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(16)
            PSDialogFooter(message: message, tone: messageTone) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Validate", icon: "checkmark.circle") {
                        validate(publish: false)
                    }
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Publish to Library", style: .primary, shortcut: .defaultAction) {
                        validate(publish: true)
                    }
                }
            }
        }
        .frame(width: 800, height: 660)
        .background(Color(nsColor: PSColor.panel))
    }

    private var graphics: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer()
                PSSegmented(options: [("Schematic", "Schematic"), ("Breadboard", "Breadboard"),
                                      ("PCB footprint", "PCB footprint")],
                            selection: $preview, height: 24, fontSize: 11)
                    .frame(width: 310)
                Spacer()
            }
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: PSColor.canvas))
                PSDialogPreviewGrid()
                if preview == "PCB footprint" {
                    FootprintPreview(pads: definition.pads)
                } else {
                    PartDrawing(part: previewPart, level: 0, levels: [:])
                        .scaleEffect(2)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Symbol graphics").font(.system(size: 11.5, weight: .semibold))
                    Text(definition.graphics.isEmpty
                         ? "Add a shape to draw the component body."
                         : "\(definition.graphics.count) shape\(definition.graphics.count == 1 ? "" : "s") · points in millimeters")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
                Spacer()
                PSToolMenu(icon: "plus", title: "Add shape") {
                    ForEach(["rect", "ellipse", "poly", "arc", "text"], id: \.self) { type in
                        Button(type.capitalized) {
                            let points = [GraphicPoint(x: -3, y: -3), GraphicPoint(x: 3, y: 3)]
                            let p = type == "arc" ? points + [GraphicPoint(x: 3, y: -3)] : points
                            definition.graphics.append(SymbolGraphic(type: type,
                                                                     points: type == "text" ? [points[0]] : p,
                                                                     text: type == "text" ? "Text" : nil))
                            preview = "Schematic"
                        }
                    }
                }
            }
            if definition.graphics.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "square.dashed").font(.system(size: 12)).foregroundStyle(.tertiary)
                    Text("No symbol graphics yet. A body outline makes the component readable on schematics.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).frame(height: 34)
                .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(definition.graphics.indices, id: \.self) { i in
                            HStack(spacing: 6) {
                                Text(definition.graphics[i].type.capitalized)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 64, alignment: .leading)
                                TextField("Points x,y; x,y", text: Binding(get: {
                                    definition.graphics[i].points.map { "\($0.x),\($0.y)" }.joined(separator: "; ")
                                }, set: { text in
                                    let points = text.split(separator: ";").compactMap { pair -> GraphicPoint? in
                                        let a = pair.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                                        return a.count == 2 ? GraphicPoint(x: a[0], y: a[1]) : nil
                                    }
                                    if !points.isEmpty { definition.graphics[i].points = points }
                                }))
                                .psDialogField()
                                if definition.graphics[i].type == "text" {
                                    TextField("Text", text: Binding(get: { definition.graphics[i].text ?? "" },
                                                                    set: { definition.graphics[i].text = $0 }))
                                        .psDialogField().frame(width: 130)
                                }
                                PSIconButton(icon: "trash", title: "Remove shape") {
                                    definition.graphics.remove(at: i)
                                }
                            }
                        }
                    }
                    .padding(1)
                }
                .frame(maxHeight: 112)
            }
        }
    }

    private var mapping: some View {
        let columns: [(String, CGFloat)] = [
            ("Number", 58), ("Name", 156), ("Symbol X", 62), ("Symbol Y", 62),
            ("Bread X", 62), ("Bread Y", 62), ("Angle", 54), ("Length", 60)
        ]
        return VStack(alignment: .leading, spacing: 8) {
            Text("Edit symbol and breadboard coordinates in millimeters. Pin numbers connect all views.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    Text(column.0.uppercased())
                        .font(.system(size: 9, weight: .semibold)).tracking(0.3)
                        .foregroundStyle(.secondary)
                        .frame(width: column.1, alignment: .leading)
                }
                Text("ELECTRICAL").font(.system(size: 9, weight: .semibold)).tracking(0.3)
                    .foregroundStyle(.secondary).frame(width: 112, alignment: .leading)
                Spacer(minLength: 26)
            }
            PSHairline()
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(definition.pins.indices, id: \.self) { i in
                        HStack(spacing: 6) {
                            TextField("No.", text: $definition.pins[i].number)
                                .psDialogField().frame(width: 58)
                            TextField("Name", text: $definition.pins[i].name)
                                .psDialogField().frame(width: 156)
                            TextField("X", value: $definition.pins[i].symbol.x, format: .number)
                                .psDialogField().frame(width: 62)
                            TextField("Y", value: $definition.pins[i].symbol.y, format: .number)
                                .psDialogField().frame(width: 62)
                            TextField("X", value: $definition.pins[i].breadboard.x, format: .number)
                                .psDialogField().frame(width: 62)
                            TextField("Y", value: $definition.pins[i].breadboard.y, format: .number)
                                .psDialogField().frame(width: 62)
                            TextField("°", value: $definition.pins[i].angle, format: .number)
                                .psDialogField().frame(width: 54)
                            TextField("mm", value: $definition.pins[i].length, format: .number)
                                .psDialogField().frame(width: 60)
                            PSMenuField(title: definition.pins[i].electrical, width: 112) {
                                ForEach(["input", "output", "bidirectional", "tri_state", "passive",
                                         "power_in", "power_out", "no_connect"], id: \.self) { type in
                                    Button(type) { definition.pins[i].electrical = type }
                                }
                            }
                            PSIconButton(icon: "trash", title: "Remove pin") {
                                definition.pins.remove(at: i)
                            }
                        }
                    }
                }
                .padding(1)
            }
            .frame(maxHeight: .infinity)
            HStack {
                PSDialogButton(title: "Add Pin", icon: "plus", compact: true) {
                    let number = (1...999).map(String.init).first { n in
                        !definition.pins.contains { $0.number == n }
                    } ?? UUID().uuidString
                    definition.pins.append(ComponentPin(number: number, name: "Pin " + number,
                                                        electrical: "input",
                                                        symbol: GraphicPoint(x: -5, y: Double(definition.pins.count) * 2.54),
                                                        angle: 0, length: 2.54,
                                                        breadboard: GraphicPoint(x: 0, y: Double(definition.pins.count) * 2.54)))
                }
                Spacer()
                Text("\(definition.pins.count) pin\(definition.pins.count == 1 ? "" : "s")")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }

    private var behavior: some View {
        Group {
            if showSpice {
                ScrollView {
                    behaviorEditor(scrollable: true)
                }
            } else {
                behaviorEditor(scrollable: false)
            }
        }
    }

    private func behaviorEditor(scrollable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Template").font(.system(size: 11.5)).foregroundStyle(.secondary)
                PSSegmented(options: [("Pins", "Pins"), ("I²C", "I²C"), ("SPI", "SPI")],
                            selection: $template, height: 24, fontSize: 11)
                    .frame(width: 190)
                PSDialogButton(title: "Insert Template", icon: "arrow.down.doc", compact: true) {
                    definition.script = template == "Pins" ? BehaviorTemplates.pin
                        : template == "I²C" ? BehaviorTemplates.i2c : BehaviorTemplates.spi
                }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("JavaScript behavior").font(.system(size: 11.5, weight: .semibold))
                Text("onEvent(state, event, context)")
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
                TextEditor(text: $definition.script)
                    .psDialogEditor()
                    .frame(maxWidth: .infinity, minHeight: 130,
                           maxHeight: scrollable ? 160 : .infinity)
            }
            Text("Events are init, pin, timer, i2c and spi. Context provides drive(pin, volts), highZ(pin), readVoltage(pin), after(ms, token), i2c(address, pins) and spi(pins).")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            spiceDisclosure
        }
        .frame(maxWidth: .infinity, maxHeight: scrollable ? nil : .infinity, alignment: .topLeading)
    }

    private var spiceDisclosure: some View {
        DisclosureGroup(isExpanded: $showSpice) {
            VStack(alignment: .leading, spacing: 8) {
                PSDialogFieldRow(label: "Subcircuit name", labelWidth: 125) {
                    TextField("Name", text: $spiceName).psDialogField()
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("SPICE source").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    TextEditor(text: $spiceText)
                        .psDialogEditor()
                        .frame(height: 62)
                }
                Text("Map each subcircuit terminal to a pin, one terminal=pin per line.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextEditor(text: $terminalMap)
                    .psDialogEditor()
                    .frame(height: 48)
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("SPICE DC subcircuit").font(.system(size: 11.5, weight: .semibold))
            }
        }
        .padding(10)
        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                PSDialogCard(title: "Component metadata", icon: "tag") {
                    VStack(alignment: .leading, spacing: 8) {
                        PSDialogFieldRow(label: "Name") {
                            TextField("Component name", text: $definition.name).psDialogField()
                        }
                        PSDialogFieldRow(label: "Version") {
                            TextField("1.0.0", text: $definition.version).psDialogField().frame(width: 140)
                            Spacer(minLength: 0)
                        }
                        PSDialogFieldRow(label: "Author / attribution") {
                            TextField("Author", text: $definition.author).psDialogField()
                        }
                        PSDialogFieldRow(label: "Source URL or attribution") {
                            TextField("Source", text: $definition.source).psDialogField()
                        }
                        PSDialogFieldRow(label: "License") {
                            TextField("License", text: $definition.license).psDialogField()
                        }
                    }
                }
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").font(.system(size: 11)).foregroundStyle(.secondary)
                    Text("Published versions are immutable. Increase the version to publish changes.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)
            }
        }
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
            } else {
                message = "Component definition is valid."
                messageTone = .success
            }
        } catch {
            message = error.localizedDescription
            messageTone = .error
        }
    }
}

struct FootprintPreview: View {
    let pads: [ComponentPad]
    var body: some View {
        GeometryReader { geometry in
            if pads.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "square.dashed").font(.system(size: 20, weight: .light)).foregroundStyle(.tertiary)
                    Text("No footprint pads in this component.").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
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
        }
    }
}
