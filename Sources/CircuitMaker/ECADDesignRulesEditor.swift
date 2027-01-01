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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Design Rules").font(.title2.bold())
                Spacer()
                Text("Millimeters").font(.caption).foregroundStyle(.secondary)
            }
            Text("Unmatched nets use the board defaults. When both nets have a rule, clearance is the larger of the two. Net classes override the board defaults for every net matching any pattern.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    boardSection
                    checksSection
                    classesSection
                }.padding(.trailing, 4)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { commit() }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 760, height: 640)
    }

    private var boardSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 14) {
                    RuleMMField(label: "Clearance", value: $board.clearance)
                    RuleMMField(label: "Trace width", value: $board.traceWidth)
                    RuleMMField(label: "Via Ø", value: $board.viaDiameter)
                    RuleMMField(label: "Via drill", value: $board.viaDrill)
                    Spacer()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Copper layers").font(.caption).foregroundStyle(.secondary)
                        Picker("Copper layers", selection: Binding<Int>(get: { board.copperLayers.count }, set: { count in
                            board.copperLayers = count == 4
                                ? [.topCopper, .innerCopper1, .innerCopper2, .bottomCopper]
                                : [.topCopper, .bottomCopper]
                        })) {
                            Text("2 layers").tag(2)
                            Text("4 layers").tag(4)
                        }.labelsHidden().pickerStyle(.segmented).frame(width: 160)
                    }
                }
                Text("Routing defaults for nets without a matching class. Vias must have a larger diameter than drill.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(4)
        } label: {
            Label("Board defaults", systemImage: "gearshape")
        }
    }

    private var checksSection: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 14) {
                    RuleMMField(label: "Hole spacing", value: $board.holeClearance)
                    RuleMMField(label: "Min annular ring", value: $board.minAnnularRing)
                    RuleMMField(label: "Courtyard clearance", value: $board.courtyardClearance)
                    Spacer()
                }
                Text("DRC requires this edge-to-edge spacing between drilled holes (pads, vias and board-drilled mechanical holes), at least this copper ring around plated pad and via drills, and this gap between placed component courtyards. Courtyard clearance 0 flags overlap only.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(4)
        } label: {
            Label("Manufacturing checks", systemImage: "checkmark.shield")
        }
    }

    private var classesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Net classes").font(.headline)
                Text("\(classes.count)").foregroundStyle(.secondary)
                Spacer()
                Button {
                    addClass()
                } label: {
                    Label("Add class", systemImage: "plus")
                }
            }
            if classes.isEmpty {
                Text("No net classes yet. Every net uses the board defaults above.")
                    .font(.callout).foregroundStyle(.secondary).padding(.vertical, 6)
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
                TextField("Class name", text: $draft.name).textFieldStyle(.roundedBorder).font(.headline)
                Text("Priority").font(.caption).foregroundStyle(.secondary)
                TextField("0", value: $draft.priority, format: .number).frame(width: 46).textFieldStyle(.roundedBorder)
                Button(role: .destructive, action: onRemove) { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Remove net class")
            }
            HStack(spacing: 8) {
                Text("Patterns").font(.caption).foregroundStyle(.secondary)
                TextField("+5V, GND, SIG_*", text: $draft.patternsText).textFieldStyle(.roundedBorder)
            }
            Text(matchSummary).font(.caption)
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
                        .frame(width: 58).textFieldStyle(.roundedBorder)
                    Text("mm").font(.caption).foregroundStyle(.secondary)
                }
            }.font(.caption)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.25)))
    }
}

private struct RuleMMField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 3) {
                TextField("mm", value: $value, format: .number.precision(.fractionLength(0...3)))
                    .frame(width: 62).textFieldStyle(.roundedBorder)
                Text("mm").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
