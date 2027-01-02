import SwiftUI
import ECADCore

struct ECADFootprintEditor: View {
    let component: ECADComponent
    let save: (ECADCore.PCBFootprint, [String: [String]]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var footprint: ECADCore.PCBFootprint
    @State private var mapping: [String: String]
    @State private var verified: Bool
    @State private var error: String?

    init(component: ECADComponent, save: @escaping (ECADCore.PCBFootprint, [String: [String]]) throws -> Void) {
        self.component = component; self.save = save
        _footprint = State(initialValue: component.footprint)
        _mapping = State(initialValue: Dictionary(uniqueKeysWithValues: component.symbol.pins.map {
            ($0.pinNumber, component.padNumbers(for: $0.pinNumber).joined(separator: ", "))
        }))
        _verified = State(initialValue: !component.footprint.needsReview)
    }

    private var invalidPads: Bool {
        footprint.pads.contains {
            $0.padNumber.isEmpty || $0.size.width <= 0 || $0.size.height <= 0
                || ($0.drillDiameter ?? 0) >= min($0.size.width, $0.size.height)
        }
    }

    private var pinListHeight: CGFloat {
        min(124, CGFloat(max(1, component.symbol.pins.count)) * 31 + 2)
    }

    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(
                icon: "square.dashed",
                title: "Footprint · \(component.designator)",
                subtitle: "Dimensions and positions are in millimeters. Map each symbol pin to its physical pad numbers."
            )
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PSDialogCard(title: "Pads", icon: "rectangle.grid.2x2") {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                columnHeader("Pad", width: 58)
                                columnHeader("X", width: 84)
                                columnHeader("Y", width: 84)
                                columnHeader("Width", width: 84)
                                columnHeader("Height", width: 84)
                                columnHeader("Drill", width: 84)
                                columnHeader("Shape", width: 105)
                                Spacer(minLength: 26)
                            }
                            PSHairline()
                            if footprint.pads.isEmpty {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.dashed").font(.system(size: 12)).foregroundStyle(.tertiary)
                                    Text("No pads yet. Add a pad to define the physical footprint.")
                                        .font(.system(size: 11)).foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .frame(height: 44)
                            } else {
                                ScrollView {
                                    VStack(spacing: 5) {
                                        ForEach(footprint.pads.indices, id: \.self) { i in
                                            padRow(i)
                                        }
                                    }
                                    .padding(1)
                                }
                                .frame(height: min(142, CGFloat(footprint.pads.count) * 31 + 2))
                            }
                            HStack {
                                PSDialogButton(title: "Add pad", icon: "plus", compact: true) {
                                    let used = Set(footprint.pads.map(\.padNumber))
                                    var n = 1
                                    while used.contains(String(n)) { n += 1 }
                                    footprint.pads.append(.init(padNumber: String(n), position: .init(x: 0, y: 0),
                                                                 size: .init(width: 1.8, height: 1.8),
                                                                 drillDiameter: 0.9))
                                }
                                Spacer()
                                Text("\(footprint.pads.count) pad\(footprint.pads.count == 1 ? "" : "s")")
                                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    PSDialogCard(title: "Pin mapping", icon: "arrow.left.arrow.right") {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(component.symbol.pins, id: \.pinNumber) { pin in
                                    HStack(spacing: 8) {
                                        Text("\(pin.pinNumber) · \(pin.pinName)")
                                            .font(.system(size: 11.5))
                                            .lineLimit(1)
                                            .frame(width: 150, alignment: .leading)
                                        TextField("Pad numbers", text: Binding(
                                            get: { mapping[pin.pinNumber] ?? "" },
                                            set: { mapping[pin.pinNumber] = $0 }))
                                            .psDialogField()
                                    }
                                }
                            }
                            .padding(1)
                        }
                        .frame(height: pinListHeight)
                    }
                    Toggle("I verified the footprint dimensions and pin mapping", isOn: $verified)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5))
                }
                .padding(16)
            }
            PSDialogFooter(message: error ?? "", tone: .error) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Save", style: .primary, enabled: !invalidPads,
                                   shortcut: .defaultAction) { saveFootprint() }
                }
            }
        }
        .frame(width: 700, height: 480)
        .background(Color(nsColor: PSColor.panel))
    }

    private func columnHeader(_ title: String, width: CGFloat) -> some View {
        Text(title.uppercased())
            .font(.system(size: 9, weight: .semibold)).tracking(0.3)
            .foregroundStyle(.secondary)
            .frame(width: width, alignment: .leading)
    }

    private func padRow(_ i: Int) -> some View {
        HStack(spacing: 5) {
            TextField("Pad", text: $footprint.pads[i].padNumber)
                .psDialogField().frame(width: 58)
            numberField($footprint.pads[i].position.x, width: 84)
            numberField($footprint.pads[i].position.y, width: 84)
            numberField($footprint.pads[i].size.width, width: 84)
            numberField($footprint.pads[i].size.height, width: 84)
            TextField("mm", value: Binding(
                get: { footprint.pads[i].drillDiameter ?? 0 },
                set: { footprint.pads[i].drillDiameter = $0 > 0 ? $0 : nil }), format: .number)
                .psDialogField().frame(width: 84)
            PSMenuField(title: footprint.pads[i].shape.rawValue, width: 105) {
                ForEach([PadShape.rect, .circle, .obround, .roundrect], id: \.self) { shape in
                    Button(shape.rawValue) { footprint.pads[i].shape = shape }
                }
            }
            PSIconButton(icon: "minus.circle", title: "Remove pad") {
                footprint.pads.remove(at: i)
            }
        }
    }

    private func numberField(_ value: Binding<Double>, width: CGFloat) -> some View {
        TextField("mm", value: value, format: .number.precision(.fractionLength(0...3)))
            .psDialogField().frame(width: width)
    }

    private func saveFootprint() {
        var f = footprint
        f.needsReview = !verified
        let m = mapping.mapValues {
            $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        do { try save(f, m); dismiss() } catch { self.error = error.localizedDescription }
    }
}
