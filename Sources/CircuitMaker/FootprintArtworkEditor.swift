import SwiftUI
import Foundation

struct FootprintArtworkEditor: View {
    @Binding var graphics: [FootprintGraphic]
    let pads: [PCBPad]
    @Environment(\.dismiss) private var dismiss
    @State private var draft: [FootprintGraphic] = []
    @State private var selected: Int?
    @State private var coordinates = ""
    @State private var message = ""

    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(
                icon: "scribble",
                title: "Footprint Outlines",
                subtitle: "Draw silkscreen, fabrication, and courtyard graphics. Coordinates and stroke widths are in millimeters."
            ) {
                PSToolMenu(icon: "plus", title: "Add graphic") {
                    ForEach(["line", "rect", "circle", "arc", "polygon", "text", "reference"], id: \.self) { type in
                        Button(type.capitalized) { addGraphic(type) }
                    }
                }
            }
            PSHairline()
            HStack(alignment: .top, spacing: 12) {
                preview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(red: 0.07, green: 0.23, blue: 0.20), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(nsColor: PSColor.hairlineStrong), lineWidth: 0.5))
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Graphics").font(.system(size: 11.5, weight: .semibold))
                        ScrollView {
                            VStack(spacing: 2) {
                                if draft.isEmpty {
                                    Text("No graphics yet. Use Add graphic to place outlines or labels.")
                                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(8)
                                } else {
                                    ForEach(draft.indices, id: \.self) { i in
                                        Button {
                                            if saveCoordinates() { select(i) }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: graphicIcon(draft[i].type))
                                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                                                    .frame(width: 14)
                                                Text("\(draft[i].layer) · \(draft[i].type)")
                                                    .font(.system(size: 11)).lineLimit(1)
                                                    .foregroundStyle(.primary.opacity(0.9))
                                                Spacer(minLength: 0)
                                            }
                                            .padding(.horizontal, 6).frame(height: 24)
                                            .background(selected == i ? Color(nsColor: PSColor.rowSelection) : Color.clear,
                                                        in: RoundedRectangle(cornerRadius: 4))
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(2)
                        }
                        .frame(height: 132)
                        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
                    }
                    if let i = selected, draft.indices.contains(i) {
                        selectedEditor(i)
                    } else {
                        Text("Select a graphic to edit its layer, width, and coordinates.")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 272)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            PSDialogFooter(message: footerMessage, tone: message.isEmpty ? .neutral : .error) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Apply", style: .primary, shortcut: .defaultAction) { apply() }
                }
            }
        }
        .frame(width: 760, height: 560)
        .background(Color(nsColor: PSColor.panel))
        .onAppear { draft = graphics; select(draft.isEmpty ? nil : 0) }
    }

    private var footerMessage: String {
        message.isEmpty ? "Edit coordinates and press Return to update the preview." : message
    }

    private func graphicIcon(_ type: String) -> String {
        switch type {
        case "circle", "arc": return "circle"
        case "text", "reference": return "textformat"
        case "polygon": return "pentagon"
        default: return "square.dashed"
        }
    }

    @ViewBuilder private func selectedEditor(_ i: Int) -> some View {
        let title = draft[i].type
        PSDialogCard(title: "\(title.capitalized) \(i + 1)", icon: graphicIcon(title)) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Layer").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        PSMenuField(title: draft[i].layer) {
                            ForEach(["F.SilkS", "F.Fab", "F.CrtYd"], id: \.self) { layer in
                                Button(layer) { draft[i].layer = layer }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Width (mm)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        TextField("mm", value: $draft[i].width, format: .number)
                            .psDialogField().frame(width: 78)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Points (x,y; x,y)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    TextField("x,y; x,y", text: $coordinates)
                        .psDialogField().onSubmit { _ = saveCoordinates() }
                }
                if draft[i].type == "text" {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Text").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        TextField("Text", text: Binding(
                            get: { draft[i].text ?? "" },
                            set: { draft[i].text = $0 })).psDialogField()
                    }
                }
                HStack {
                    Spacer()
                    PSDialogButton(title: "Remove Graphic", icon: "trash", style: .destructive, compact: true) {
                        guard saveCoordinates() else { return }
                        draft.remove(at: i)
                        select(draft.isEmpty ? nil : min(i, draft.count - 1))
                    }
                }
            }
        }
    }

    private func addGraphic(_ type: String) {
        guard saveCoordinates() else { return }
        let points: [GraphicPoint]
        switch type {
        case "arc", "polygon":
            points = [GraphicPoint(x: -2, y: 0), GraphicPoint(x: 0, y: -2), GraphicPoint(x: 2, y: 0)]
        case "text", "reference":
            points = [GraphicPoint(x: 0, y: -3)]
        default:
            points = [GraphicPoint(x: -2, y: -2), GraphicPoint(x: 2, y: 2)]
        }
        draft.append(FootprintGraphic(type: type, layer: "F.SilkS", points: points, width: 0.12,
                                      text: type == "text" ? "TEXT" : nil))
        select(draft.count - 1)
    }

    private func apply() {
        guard saveCoordinates() else { return }
        guard draft.allSatisfy({ $0.width.isFinite && $0.width >= 0.05 && $0.width <= 2 }) else {
            message = "Use a stroke width between 0.05 and 2 mm."
            return
        }
        graphics = draft
        dismiss()
    }

    private func select(_ index: Int?) {
        selected = index
        if let index, draft.indices.contains(index) {
            coordinates = draft[index].points
                .map { "\(coordinateText($0.x)),\(coordinateText($0.y))" }
                .joined(separator: "; ")
        } else {
            coordinates = ""
        }
        message = ""
    }

    private func coordinateText(_ value: Double) -> String {
        var text = String(format: "%.3f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    private func saveCoordinates() -> Bool {
        guard let i = selected, draft.indices.contains(i) else { return true }
        let points = coordinates.split(separator: ";").compactMap { pair -> GraphicPoint? in
            let values = pair.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard values.count == 2, values.allSatisfy({ $0.isFinite && abs($0) < 100_000 }) else { return nil }
            return GraphicPoint(x: values[0], y: values[1])
        }
        let type = draft[i].type
        let minimum = ["text", "reference", "value"].contains(type) ? 1 : ["arc", "polygon"].contains(type) ? 3 : 2
        guard points.count >= minimum else {
            message = "Enter at least \(minimum) valid x,y points."
            return false
        }
        draft[i].points = points
        message = ""
        return true
    }

    private var preview: some View {
        Canvas { ctx, size in
            let points = pads.map { PCBPoint($0.position.x, $0.position.y) } +
                draft.flatMap { $0.points.map { PCBPoint($0.x, $0.y) } }
            let minX = points.map(\.x).min() ?? -5, maxX = points.map(\.x).max() ?? 5
            let minY = points.map(\.y).min() ?? -5, maxY = points.map(\.y).max() ?? 5
            let scale = min((size.width - 40) / max(4, maxX - minX + 3), (size.height - 40) / max(4, maxY - minY + 3))
            var local = ctx
            local.translateBy(x: size.width / 2, y: size.height / 2)
            local.scaleBy(x: scale, y: scale)
            local.translateBy(x: -(minX + maxX) / 2, y: -(minY + maxY) / 2)
            func path(_ points: [PCBPoint]) -> Path {
                var p = Path()
                if let first = points.first {
                    p.move(to: first.cg)
                    for point in points.dropFirst() { p.addLine(to: point.cg) }
                }
                return p
            }
            let footprint = PCBFootprint(id: "", name: "", x: 0, y: 0, pads: pads)
            for (i, g) in draft.enumerated() {
                let color: Color = selected == i ? .cyan : g.layer == "F.CrtYd" ? .purple : g.layer == "F.Fab" ? .gray : .white
                if let point = g.points.first, ["text", "reference", "value"].contains(g.type) {
                    local.draw(Text(g.text ?? g.type.uppercased()).font(.system(size: 1.1)).foregroundStyle(color),
                               at: CGPoint(x: point.x, y: point.y))
                } else {
                    for points in PCBArtwork.paths(g, footprint: footprint) {
                        local.stroke(path(points), with: .color(color),
                                     style: StrokeStyle(lineWidth: max(g.width, 0.06), lineCap: .round))
                    }
                }
            }
            for pad in pads {
                let c = pad.position
                local.fill(Path(ellipseIn: CGRect(x: c.x - pad.width / 2, y: c.y - pad.height / 2,
                                                  width: pad.width, height: pad.height)),
                           with: .color(.orange))
                local.draw(Text(pad.number).font(.system(size: 0.9)).foregroundStyle(.black), at: c.cg)
            }
        }
    }
}
