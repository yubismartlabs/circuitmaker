import SwiftUI

struct FootprintArtworkEditor: View {
    @Binding var graphics: [FootprintGraphic]
    let pads: [PCBPad]
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [FootprintGraphic] = []
    @State private var selected: Int?
    @State private var coordinates = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Footprint outlines").font(.title2.bold())
                Spacer()
                Menu("Add graphic") {
                    ForEach(["line","rect","circle","arc","polygon","text","reference"], id: \.self) { type in
                        Button(type.capitalized) {
                            guard saveCoordinates() else { return }
                            let points: [GraphicPoint]
                            switch type {
                            case "arc", "polygon": points = [GraphicPoint(x: -2,y: 0),GraphicPoint(x: 0,y: -2),GraphicPoint(x: 2,y: 0)]
                            case "text", "reference": points = [GraphicPoint(x: 0,y: -3)]
                            default: points = [GraphicPoint(x: -2,y: -2),GraphicPoint(x: 2,y: 2)]
                            }
                            draft.append(FootprintGraphic(type: type, layer: "F.SilkS", points: points, width: 0.12,
                                                          text: type == "text" ? "TEXT" : nil))
                            select(draft.count-1)
                        }
                    }
                }.fixedSize()
            }
            HStack(alignment: .top) {
                preview.frame(minWidth: 300, maxWidth: .infinity, minHeight: 300)
                    .background(Color(red: 0.07, green: 0.23, blue: 0.20), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading) {
                    List(selection: Binding(get: { selected }, set: { index in
                        if saveCoordinates() { select(index) }
                    })) {
                        ForEach(draft.indices, id: \.self) { i in
                            Text("\(draft[i].layer) · \(draft[i].type)").tag(i)
                        }
                    }.frame(height: 140)
                    if let i = selected, draft.indices.contains(i) {
                        Picker("Layer", selection: $draft[i].layer) {
                            ForEach(["F.SilkS","F.Fab","F.CrtYd"], id: \.self) { Text($0).tag($0) }
                        }
                        TextField("Width (mm)", value: $draft[i].width, format: .number)
                        Text("Points in millimeters").font(.caption)
                        TextField("x,y; x,y", text: $coordinates).onSubmit { _ = saveCoordinates() }
                        if draft[i].type == "text" {
                            TextField("Text", text: Binding(get: { draft[i].text ?? "" }, set: { draft[i].text = $0 }))
                        }
                        Button("Remove Graphic", role: .destructive) {
                            draft.remove(at: i); select(draft.isEmpty ? nil : min(i,draft.count-1))
                        }
                    }
                }.frame(width: 240)
            }
            Text(message.isEmpty ? "Edit coordinates and press Return to update the preview." : message)
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard saveCoordinates(), draft.allSatisfy({ $0.width.isFinite && $0.width >= 0.05 && $0.width <= 2 }) else {
                        message = "Use a stroke width between 0.05 and 2 mm."; return
                    }
                    graphics = draft; dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(16).frame(width: 720, height: 480)
            .onAppear { draft = graphics; select(draft.isEmpty ? nil : 0) }
    }
    private func select(_ index: Int?) {
        selected = index
        if let index, draft.indices.contains(index) {
            coordinates = draft[index].points.map { "\($0.x),\($0.y)" }.joined(separator: "; ")
        } else { coordinates = "" }
        message = ""
    }
    private func saveCoordinates() -> Bool {
        guard let i = selected, draft.indices.contains(i) else { return true }
        let points = coordinates.split(separator: ";").compactMap { pair -> GraphicPoint? in
            let values = pair.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard values.count == 2, values.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return nil }
            return GraphicPoint(x: values[0], y: values[1])
        }
        let type = draft[i].type
        let minimum = ["text","reference","value"].contains(type) ? 1 : ["arc","polygon"].contains(type) ? 3 : 2
        guard points.count >= minimum else { message = "Enter at least \(minimum) valid x,y points."; return false }
        draft[i].points = points
        return true
    }
    private var preview: some View {
        Canvas { ctx, size in
            let points = pads.map { PCBPoint($0.position.x,$0.position.y) } +
                draft.flatMap { $0.points.map { PCBPoint($0.x,$0.y) } }
            let minX = points.map(\.x).min() ?? -5, maxX = points.map(\.x).max() ?? 5
            let minY = points.map(\.y).min() ?? -5, maxY = points.map(\.y).max() ?? 5
            let scale = min((size.width-40)/max(4,maxX-minX+3), (size.height-40)/max(4,maxY-minY+3))
            var local = ctx
            local.translateBy(x: size.width/2, y: size.height/2)
            local.scaleBy(x: scale, y: scale)
            local.translateBy(x: -(minX+maxX)/2, y: -(minY+maxY)/2)
            func path(_ points: [PCBPoint]) -> Path {
                var p = Path()
                if let first = points.first { p.move(to: first.cg); for point in points.dropFirst() { p.addLine(to: point.cg) } }
                return p
            }
            let footprint = PCBFootprint(id: "", name: "", pads: pads)
            for (i,g) in draft.enumerated() {
                let color: Color = selected == i ? .cyan : g.layer == "F.CrtYd" ? .purple : g.layer == "F.Fab" ? .gray : .white
                if let point = g.points.first, ["text","reference","value"].contains(g.type) {
                    local.draw(Text(g.text ?? g.type.uppercased()).font(.system(size: 1.1)).foregroundStyle(color),
                               at: CGPoint(x: point.x,y: point.y))
                } else {
                    for points in PCBArtwork.paths(g, footprint: footprint) {
                        local.stroke(path(points), with: .color(color), style: StrokeStyle(lineWidth: max(g.width,0.06), lineCap: .round))
                    }
                }
            }
            for pad in pads {
                let c = pad.position
                local.fill(Path(ellipseIn: CGRect(x: c.x-pad.width/2,y: c.y-pad.height/2,width: pad.width,height: pad.height)),
                           with: .color(.orange))
                local.draw(Text(pad.number).font(.system(size: 0.9)).foregroundStyle(.black), at: c.cg)
            }
        }
    }
}
