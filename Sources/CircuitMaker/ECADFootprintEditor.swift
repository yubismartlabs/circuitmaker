import SwiftUI
import ECADCore

struct ECADFootprintEditor: View {
    let component: ECADComponent
    let save: (ECADCore.PCBFootprint,[String:[String]]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var footprint: ECADCore.PCBFootprint
    @State private var mapping: [String:String]
    @State private var verified: Bool
    @State private var error: String?
    init(component: ECADComponent, save: @escaping (ECADCore.PCBFootprint,[String:[String]]) throws -> Void) {
        self.component = component; self.save = save
        _footprint = State(initialValue: component.footprint)
        _mapping = State(initialValue: Dictionary(uniqueKeysWithValues: component.symbol.pins.map {
            ($0.pinNumber,component.padNumbers(for: $0.pinNumber).joined(separator: ", "))
        }))
        _verified = State(initialValue: !component.footprint.needsReview)
    }
    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("Footprint · " + component.designator).font(.title2.bold())
            Text("Dimensions and positions are in millimeters. Map each symbol pin to its physical pad numbers.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("Pad").frame(width: 48)
                Text("X").frame(width: 55); Text("Y").frame(width: 55)
                Text("Width").frame(width: 55); Text("Height").frame(width: 55)
                Text("Drill").frame(width: 55); Text("Shape").frame(width: 90)
            }.font(.caption.bold())
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(footprint.pads.indices,id: \.self) { i in
                        HStack {
                            TextField("Pad",text: $footprint.pads[i].padNumber).frame(width: 48)
                            number($footprint.pads[i].position.x)
                            number($footprint.pads[i].position.y)
                            number($footprint.pads[i].size.width)
                            number($footprint.pads[i].size.height)
                            number(Binding(get: { footprint.pads[i].drillDiameter ?? 0 },set: {
                                footprint.pads[i].drillDiameter = $0 > 0 ? $0 : nil
                            }))
                            Picker("Shape",selection: $footprint.pads[i].shape) {
                                ForEach([PadShape.rect,.circle,.obround,.roundrect],id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().frame(width: 95)
                            Button { footprint.pads.remove(at: i) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }.textFieldStyle(.roundedBorder)
                    }
                }
            }.frame(minHeight: 100,idealHeight: 170,maxHeight: 220)
            Button("Add pad") {
                let used = Set(footprint.pads.map(\.padNumber))
                var n = 1
                while used.contains(String(n)) { n += 1 }
                footprint.pads.append(.init(padNumber: String(n),position: .init(x: 0,y: 0),
                                             size: .init(width: 1.8,height: 1.8),drillDiameter: 0.9))
            }
            Divider()
            Text("Pin mapping").font(.headline)
            ScrollView {
                VStack(alignment: .leading,spacing: 6) {
                    ForEach(component.symbol.pins,id: \.pinNumber) { pin in
                        HStack {
                            Text(pin.pinNumber + " · " + pin.pinName).frame(width: 115,alignment: .leading)
                            TextField("Pad numbers",text: Binding(get: { mapping[pin.pinNumber] ?? "" },
                                                                 set: { mapping[pin.pinNumber] = $0 }))
                        }
                    }
                }
            }.frame(minHeight: 65,idealHeight: 110,maxHeight: 150)
            Toggle("I verified the footprint dimensions and pin mapping",isOn: $verified)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    var f = footprint
                    f.needsReview = !verified
                    let m = mapping.mapValues { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
                    do { try save(f,m); dismiss() } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(footprint.pads.contains {
                    $0.padNumber.isEmpty || $0.size.width <= 0 || $0.size.height <= 0 ||
                    ($0.drillDiameter ?? 0) >= min($0.size.width,$0.size.height)
                })
            }
        }.padding(20).frame(width: 600,height: 520)
    }
    private func number(_ value: Binding<Double>) -> some View {
        TextField("mm",value: value,format: .number.precision(.fractionLength(0...3))).frame(width: 55)
    }
}
