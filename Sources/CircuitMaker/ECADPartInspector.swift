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
        Binding(get: { draft.supplyInfo.first ?? .init(manufacturer: "", mpn: "", distributor: "", distributorSKU: "") },
                set: { if draft.supplyInfo.isEmpty { draft.supplyInfo = [$0] } else { draft.supplyInfo[0] = $0 } })
    }

    private var asset: Binding<Component3DAsset> {
        Binding(get: { draft.model3D ?? .init(file: "") }, set: { draft.model3D = $0 })
    }

    private var hasSupplierContent: Bool {
        !draft.supplyInfo.isEmpty || !price.trimmingCharacters(in: .whitespaces).isEmpty
            || !stock.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(
                icon: "slider.horizontal.3",
                title: "\(draft.designator) Properties",
                subtitle: "Edit part value, preferred supplier snapshot, and mechanical model. Supplier data is stored as a local snapshot."
            )
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    PSDialogCard(title: "Part", icon: "cpu") {
                        VStack(alignment: .leading, spacing: 8) {
                            PSDialogFieldRow(label: "Value", labelWidth: 96) {
                                TextField("Value", text: $draft.value).psDialogField()
                            }
                            PSDialogFieldRow(label: "MPN", labelWidth: 96) {
                                TextField("Manufacturer part number", text: Binding(
                                    get: { draft.mpn ?? "" },
                                    set: { draft.mpn = $0.isEmpty ? nil : $0 })).psDialogField()
                            }
                        }
                    }
                    PSDialogCard(title: "Preferred supplier snapshot", icon: "shippingbox") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .top, spacing: 10) {
                                supplierField("Manufacturer", text: supplier.manufacturer)
                                supplierField("Manufacturer part number", text: supplier.mpn)
                            }
                            HStack(alignment: .top, spacing: 10) {
                                supplierField("Distributor", text: supplier.distributor)
                                supplierField("Distributor SKU", text: supplier.distributorSKU)
                            }
                            HStack(alignment: .top, spacing: 10) {
                                supplierField("Unit price", text: $price)
                                supplierField("Currency", text: Binding(
                                    get: { supplier.wrappedValue.currency ?? "" },
                                    set: { supplier.wrappedValue.currency = $0.isEmpty ? nil : $0 }))
                                supplierField("Stock count", text: $stock)
                            }
                            HStack(alignment: .bottom, spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Lifecycle").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                    PSMenuField(title: supplier.wrappedValue.lifecycleStatus.rawValue.capitalized,
                                                width: 150) {
                                        ForEach([LifecycleStatus.active, .nrnd, .obsolete, .unknown], id: \.self) { status in
                                            Button(status.rawValue.capitalized) {
                                                supplier.wrappedValue.lifecycleStatus = status
                                            }
                                        }
                                    }
                                }
                                Spacer()
                                PSDialogButton(title: "Clear preferred supplier", icon: "xmark",
                                               enabled: hasSupplierContent, compact: true) {
                                    draft.supplyInfo = []; price = ""; stock = ""
                                }
                            }
                        }
                    }
                    PSDialogCard(title: "Mechanical model", icon: "cube") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Image(systemName: draft.model3D == nil ? "cube.transparent" : "cube")
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                                Text(draft.model3D?.file ?? "Estimated body")
                                    .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 6)
                                PSDialogButton(title: "Link model…", icon: "folder", compact: true) {
                                    chooseModel()
                                }
                                PSDialogButton(title: "Remove", enabled: draft.model3D != nil, compact: true) {
                                    draft.model3D = nil
                                }
                            }
                            if draft.model3D != nil {
                                PSDialogFieldRow(label: "Offset mm", labelWidth: 76) {
                                    vectorFields(asset.offset)
                                }
                                PSDialogFieldRow(label: "Rotation °", labelWidth: 76) {
                                    vectorFields(asset.rotation)
                                }
                            }
                            PSDialogFieldRow(label: "Body height", labelWidth: 76) {
                                TextField("2.5", value: Binding(
                                    get: { draft.bodyHeightMM ?? 2.5 },
                                    set: { draft.bodyHeightMM = $0 }), format: .number)
                                    .psDialogField().frame(width: 76)
                                Text("mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
                                Spacer(minLength: 0)
                            }
                            Text("USDZ and OBJ models are linked by file path. Convert STEP models before linking.")
                                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(16)
            }
            PSDialogFooter(message: error ?? "", tone: .error) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Apply", style: .primary, shortcut: .defaultAction) { apply() }
                }
            }
        }
        .frame(width: 600, height: 660)
        .background(Color(nsColor: PSColor.panel))
    }

    private func supplierField(_ label: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            TextField(label, text: text).psDialogField()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func vectorFields(_ value: Binding<ECADVector3>) -> some View {
        HStack(spacing: 6) {
            axisField("X", value: value.x)
            axisField("Y", value: value.y)
            axisField("Z", value: value.z)
        }
    }

    private func axisField(_ axis: String, value: Binding<Float>) -> some View {
        HStack(spacing: 4) {
            Text(axis).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary)
            TextField(axis, value: value, format: .number).psDialogField()
        }
        .frame(maxWidth: .infinity)
    }

    private func chooseModel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["usdz", "obj"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var a = draft.model3D ?? .init(file: "")
        a.file = url.path
        draft.model3D = a
    }

    private func apply() {
        let p = price.trimmingCharacters(in: .whitespacesAndNewlines)
        let s = stock.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = Decimal(string: p, locale: Locale(identifier: "en_US_POSIX")), count = Int(s)
        guard p.isEmpty || (amount.map { $0 >= 0 && !$0.isNaN } ?? false),
              s.isEmpty || (count.map { $0 >= 0 } ?? false) else {
            error = "Enter a nonnegative price and whole stock count."; return
        }
        var info = supplier.wrappedValue
        info.unitPrice = p.isEmpty ? nil : amount; info.stockCount = s.isEmpty ? nil : count
        let hasInfo = !info.manufacturer.isEmpty || !info.mpn.isEmpty || !info.distributor.isEmpty
            || !info.distributorSKU.isEmpty || info.unitPrice != nil || info.stockCount != nil
        if hasInfo {
            if info != original.supplyInfo.first { info.updatedAt = Date() }
            if draft.supplyInfo.isEmpty { draft.supplyInfo = [info] } else { draft.supplyInfo[0] = info }
        } else if !draft.supplyInfo.isEmpty { draft.supplyInfo.removeFirst() }
        do { try commit(draft); dismiss() } catch { self.error = error.localizedDescription }
    }
}
