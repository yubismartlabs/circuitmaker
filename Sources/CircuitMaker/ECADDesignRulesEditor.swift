import SwiftUI
import ECADCore

/// Sheet for editing board-wide routing defaults and named net classes.
struct ECADDesignRulesEditor: View {
    let netNames: [String]
    let save: (ECADBoard) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var board: ECADBoard
    @State private var classes: [NetClassDraft]
    @State private var error: String?

    init(board: ECADBoard, netNames: [String], save: @escaping (ECADBoard) throws -> Void) {
        self.netNames = netNames
        self.save = save
        _board = State(initialValue: board)
        _classes = State(initialValue: board.netClasses.map(NetClassDraft.init))
    }

    private var sheetHeight: CGFloat {
        classes.isEmpty ? 508 : min(720, 508 + CGFloat(classes.count) * 136)
    }

    var body: some View {
        VStack(spacing: 0) {
            PSDialogHeader(icon: "ruler", title: "Design Rules",
                           subtitle: "Unmatched nets use the board defaults. When both nets have a rule, clearance is the larger of the two. Net classes override the board defaults for every net matching any pattern. All dimensions are in millimeters.")
            PSHairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    boardSection
                    checksSection
                    classesSection
                }
                .padding(16)
            }
            PSDialogFooter(message: error ?? "", tone: .error) {
                HStack(spacing: 8) {
                    PSDialogButton(title: "Cancel", shortcut: .cancelAction) { dismiss() }
                    PSDialogButton(title: "Save", style: .primary, shortcut: .defaultAction) { commit() }
                }
            }
        }
        .frame(width: 760, height: sheetHeight)
        .background(Color(nsColor: PSColor.panel))
    }

    private var boardSection: some View {
        PSDialogCard(title: "Board defaults", icon: "gearshape") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 14) {
                    RuleMMField(label: "Clearance", value: $board.clearance)
                    RuleMMField(label: "Trace width", value: $board.traceWidth)
                    RuleMMField(label: "Via Ø", value: $board.viaDiameter)
                    RuleMMField(label: "Via drill", value: $board.viaDrill)
                    Spacer(minLength: 8)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Copper layers").font(.system(size: 10.5)).foregroundStyle(.secondary)
                        PSSegmented(options: [(2, "2 layers"), (4, "4 layers")],
                                    selection: Binding<Int>(get: { board.copperLayers.count }, set: { count in
                                        board.copperLayers = count == 4
                                            ? [.topCopper, .innerCopper1, .innerCopper2, .bottomCopper]
                                            : [.topCopper, .bottomCopper]
                                    }), height: 26, fontSize: 11)
                            .frame(width: 152)
                    }
                }
                Text("Routing defaults for nets without a matching class. Vias must have a larger diameter than drill.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var checksSection: some View {
        PSDialogCard(title: "Manufacturing checks", icon: "checkmark.shield") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 14) {
                    RuleMMField(label: "Hole spacing", value: $board.holeClearance)
                    RuleMMField(label: "Min annular ring", value: $board.minAnnularRing)
                    RuleMMField(label: "Courtyard clearance", value: $board.courtyardClearance)
                    Spacer()
                }
                Text("DRC requires this edge-to-edge spacing between drilled holes (pads, vias and board-drilled mechanical holes), at least this copper ring around plated pad and via drills, and this gap between placed component courtyards. Courtyard clearance 0 flags overlap only.")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var classesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Net classes").font(.system(size: 12, weight: .semibold))
                Text("\(classes.count)").font(.system(size: 10.5)).foregroundStyle(.secondary)
                Spacer()
                PSDialogButton(title: "Add class", icon: "plus", compact: true) { addClass() }
            }
            if classes.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "tag")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color(nsColor: PSColor.well), in: RoundedRectangle(cornerRadius: 5))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("No net classes").font(.system(size: 11.5, weight: .medium))
                        Text("Every net uses the board defaults above. Add a class to override clearance, trace width, via size, or minimum width for matching names such as +5V or GND.")
                            .font(.system(size: 10.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8)
                    .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            } else {
                ForEach(classes) { item in
                    NetClassEditorCard(draft: binding(for: item.id), netNames: netNames) {
                        classes.removeAll { $0.id == item.id }
                    }
                }
            }
        }
    }

    private func binding(for id: UUID) -> Binding<NetClassDraft> {
        Binding(get: { classes.first { $0.id == id } ?? NetClassDraft() },
                set: { new in
                    if let index = classes.firstIndex(where: { $0.id == id }) { classes[index] = new }
                })
    }

    private func addClass() {
        var draft = NetClassDraft()
        draft.clearance = board.clearance
        draft.traceWidth = board.traceWidth
        draft.viaDiameter = board.viaDiameter
        draft.viaDrill = board.viaDrill
        var number = classes.count + 1
        let names = Set(classes.map { $0.name.uppercased() })
        while names.contains("CLASS \(number)") { number += 1 }
        draft.name = "Class \(number)"
        draft.priority = classes.map(\.priority).max().map { $0 + 1 } ?? 0
        classes.append(draft)
    }

    private func commit() {
        var updated = board
        updated.netClasses = classes.map { $0.model() }
        do {
            try save(updated)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct NetClassDraft: Identifiable {
    var id: UUID
    var name: String
    var patternsText: String
    var clearance: Double
    var traceWidth: Double
    var enforcesMinimum: Bool
    var minTraceWidth: Double
    var viaDiameter: Double
    var viaDrill: Double
    var priority: Int

    init(_ netClass: ECADNetClass) {
        id = netClass.id
        name = netClass.name
        patternsText = netClass.patterns.joined(separator: ", ")
        clearance = netClass.clearance
        traceWidth = netClass.traceWidth
        enforcesMinimum = netClass.minTraceWidth != nil
        minTraceWidth = netClass.minTraceWidth ?? 0.2
        viaDiameter = netClass.viaDiameter
        viaDrill = netClass.viaDrill
        priority = netClass.priority
    }

    init() {
        id = UUID()
        name = ""
        patternsText = ""
        clearance = 0.25
        traceWidth = 0.4
        enforcesMinimum = false
        minTraceWidth = 0.2
        viaDiameter = 0.8
        viaDrill = 0.4
        priority = 0
    }

    var patterns: [String] {
        patternsText.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }).map(String.init)
    }

    func model() -> ECADNetClass {
        .init(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), patterns: patterns,
              clearance: clearance, traceWidth: traceWidth,
              minTraceWidth: enforcesMinimum ? minTraceWidth : nil,
              viaDiameter: viaDiameter, viaDrill: viaDrill, priority: priority)
    }
}

private struct NetClassEditorCard: View {
    @Binding var draft: NetClassDraft
    let netNames: [String]
    let onRemove: () -> Void

    private var matched: [String] {
        let patterns = draft.patterns
        guard !patterns.isEmpty else { return [] }
        return netNames.filter { name in patterns.contains { ECADWildcard.matches($0, name) } }
    }

    private var matchSummary: String {
        if draft.patterns.isEmpty { return "Add at least one pattern to activate this class." }
        if matched.isEmpty { return "Matches no nets in this project." }
        let shown = matched.prefix(6).joined(separator: ", ")
        return "Matches \(matched.count) net\(matched.count == 1 ? "" : "s"): \(shown)\(matched.count > 6 ? " …" : "")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Class name", text: $draft.name)
                    .psDialogField().font(.system(size: 12, weight: .semibold))
                Text("Priority").font(.system(size: 10.5)).foregroundStyle(.secondary)
                TextField("0", value: $draft.priority, format: .number)
                    .psDialogField().frame(width: 48)
                PSIconButton(icon: "trash", title: "Remove net class", action: onRemove)
            }
            HStack(spacing: 8) {
                Text("Patterns").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    .frame(width: 54, alignment: .leading)
                TextField("+5V, GND, SIG_*", text: $draft.patternsText).psDialogField()
            }
            Text(matchSummary).font(.system(size: 10.5))
                .foregroundStyle(draft.patterns.isEmpty || !matched.isEmpty ? Color.secondary : Color.orange)
            HStack(alignment: .bottom, spacing: 12) {
                RuleMMField(label: "Clearance", value: $draft.clearance)
                RuleMMField(label: "Trace width", value: $draft.traceWidth)
                RuleMMField(label: "Via Ø", value: $draft.viaDiameter)
                RuleMMField(label: "Via drill", value: $draft.viaDrill)
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Toggle("Minimum trace width", isOn: $draft.enforcesMinimum).toggleStyle(.checkbox)
                if draft.enforcesMinimum {
                    TextField("mm", value: $draft.minTraceWidth, format: .number.precision(.fractionLength(0...3)))
                        .psDialogField().frame(width: 60)
                    Text("mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
                }
            }.font(.system(size: 11))
        }
        .padding(12)
        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }
}

private struct RuleMMField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 10.5)).foregroundStyle(.secondary)
            HStack(spacing: 3) {
                TextField("mm", value: $value, format: .number.precision(.fractionLength(0...3)))
                    .psDialogField().frame(width: 66)
                Text("mm").font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
    }
}
