import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ECADCore

struct ECADPartInspector: View {
    @Environment(\.dismiss) private var dismiss
    let original: ECADComponent
    @State private var draft: ECADComponent
    @State private var price: String
    @State private var stock: String
    @State private var error: String?
    var commit: (ECADComponent) throws -> Void
    init(component: ECADComponent, commit: @escaping (ECADComponent) throws -> Void) {
        original = component; _draft = State(initialValue: component); self.commit = commit
        _price = State(initialValue: component.supplyInfo.first?.unitPrice.map { NSDecimalNumber(decimal: $0).stringValue } ?? "")
        _stock = State(initialValue: component.supplyInfo.first?.stockCount.map(String.init) ?? "")
    }
    private var supplier: Binding<PartSupplyInfo> {
        Binding(get: { draft.supplyInfo.first ?? .init(manufacturer: "",mpn: "",distributor: "",distributorSKU: "") },
                set: { if draft.supplyInfo.isEmpty { draft.supplyInfo = [$0] } else { draft.supplyInfo[0] = $0 } })
    }
    private var asset: Binding<Component3DAsset> {
        Binding(get: { draft.model3D ?? .init(file: "") },set: { draft.model3D = $0 })
    }
    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            Text("\(draft.designator) properties").font(.title2.bold())
            Form {
                Section("Part") {
                    TextField("Value",text: $draft.value)
                    TextField("MPN",text: Binding(get: { draft.mpn ?? "" },set: { draft.mpn = $0.isEmpty ? nil : $0 }))
                }
                Section("Preferred supplier snapshot") {
                    TextField("Manufacturer",text: supplier.manufacturer)
                    TextField("Manufacturer part number",text: supplier.mpn)
                    TextField("Distributor",text: supplier.distributor)
                    TextField("Distributor SKU",text: supplier.distributorSKU)
                    TextField("Unit price",text: $price)
                    TextField("Currency",text: Binding(get: { supplier.wrappedValue.currency ?? "" },set: { supplier.wrappedValue.currency = $0.isEmpty ? nil : $0 }))
                    TextField("Stock count",text: $stock)
                    Picker("Lifecycle",selection: supplier.lifecycleStatus) {
                        ForEach([LifecycleStatus.active,.nrnd,.obsolete,.unknown],id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    Button("Clear preferred supplier") {
                        if !draft.supplyInfo.isEmpty { draft.supplyInfo.removeFirst() }; price = ""; stock = ""
                    }
                }
                Section("Mechanical model") {
                    HStack {
                        Text(draft.model3D?.file ?? "Estimated body").lineLimit(1).foregroundStyle(.secondary)
                        Spacer()
                        Button("Link model…") { chooseModel() }
                        Button("Remove") { draft.model3D = nil }.disabled(draft.model3D == nil)
                    }
                    if draft.model3D != nil {
                        vector("Offset mm",value: asset.offset)
                        vector("Rotation °",value: asset.rotation)
                    }
                    TextField("Estimated body height mm",value: Binding(get: { draft.bodyHeightMM ?? 2.5 },set: { draft.bodyHeightMM = $0 }),format: .number)
                    Text("USDZ and OBJ models are linked by file path. Convert STEP models before linking.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { apply() }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 520,height: 660)
    }
    private func vector(_ title: String, value: Binding<ECADVector3>) -> some View {
        HStack {
            Text(title)
            TextField("X",value: value.x,format: .number)
            TextField("Y",value: value.y,format: .number)
            TextField("Z",value: value.z,format: .number)
        }
    }
    private func chooseModel() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = ["usdz","obj"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var a = draft.model3D ?? .init(file: ""); a.file = url.path; draft.model3D = a
    }
    private func apply() {
        let p = price.trimmingCharacters(in: .whitespacesAndNewlines), s = stock.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = Decimal(string: p,locale: Locale(identifier: "en_US_POSIX")), count = Int(s)
        guard p.isEmpty || (amount.map { $0 >= 0 && !$0.isNaN } ?? false), s.isEmpty || (count.map { $0 >= 0 } ?? false) else {
            error = "Enter a nonnegative price and whole stock count."; return
        }
        var info = supplier.wrappedValue; info.unitPrice = p.isEmpty ? nil : amount; info.stockCount = s.isEmpty ? nil : count
        let hasInfo = !info.manufacturer.isEmpty || !info.mpn.isEmpty || !info.distributor.isEmpty || !info.distributorSKU.isEmpty || info.unitPrice != nil || info.stockCount != nil
        if hasInfo {
            if info != original.supplyInfo.first { info.updatedAt = Date() }
            if draft.supplyInfo.isEmpty { draft.supplyInfo = [info] } else { draft.supplyInfo[0] = info }
        } else if !draft.supplyInfo.isEmpty { draft.supplyInfo.removeFirst() }
        do { try commit(draft); dismiss() } catch { self.error = error.localizedDescription }
    }
}
