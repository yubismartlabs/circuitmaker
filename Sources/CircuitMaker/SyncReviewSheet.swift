import SwiftUI
import ECADCore

/// Explicit review step for schematic → PCB synchronization. Lists every logical
/// component and net change, highlights interactions with existing routing, and
/// applies the update only on confirmation.
struct SyncReviewSheet: View {
    @ObservedObject var model: Workspace
    @Environment(\.dismiss) private var dismiss

    private var plan: ECADSyncPlan { model.syncPlan }
    private var postApply: Bool { plan.isEmpty && !model.lastSyncConflicts.isEmpty }
    private var conflicts: [ECADSyncConflict] { plan.isEmpty ? model.lastSyncConflicts : plan.conflicts }
    private var hasChanges: Bool { !plan.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header
            PSHairline()
            if !hasChanges && conflicts.isEmpty {
                PSEmptyState(icon: "checkmark.circle",
                             title: "PCB is up to date",
                             message: model.syncBaseline == nil
                                ? "Schematic changes will be compared with the PCB after the project finishes loading."
                                : "There are no pending schematic changes. Edit the schematic, then return here to review and update the PCB.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !conflicts.isEmpty {
                            conflictSection
                        }
                        if hasChanges {
                            componentSection
                            netSection
                        } else if postApply {
                            Text("The logical changes from the last update were applied. Component placement, traces, vias, and copper zones were preserved. Resolve any highlighted routing items below on the PCB.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            PSHairline()
            footer
        }
        .frame(width: 660, height: 580)
        .background(Color(nsColor: PSColor.panel))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.orange)
                .frame(width: 26, height: 26)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(postApply ? "PCB Update Applied" : "Update PCB from Schematic")
                    .font(.system(size: 15, weight: .semibold))
                Text(headerExplanation)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if hasChanges {
                    HStack(spacing: 5) {
                        PSBadge(text: "\(plan.componentChangeCount) component\(plan.componentChangeCount == 1 ? "" : "s")")
                        PSBadge(text: "\(plan.netChangeCount) net\(plan.netChangeCount == 1 ? "" : "s")")
                        if !plan.conflicts.isEmpty {
                            PSBadge(text: "\(plan.conflicts.count) conflict\(plan.conflicts.count == 1 ? "" : "s")", color: .orange)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private var headerExplanation: String {
        if postApply {
            return "Review routing items flagged by the last synchronization."
        }
        return "Review logical changes detected between the schematic and the last synchronized baseline. Applying the update preserves component placement, traces, vias, and copper zones; stale trace connections are detached so unrouted nets show as airwires."
    }

    // MARK: Conflicts

    private var conflictSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PSSectionTitle(title: postApply ? "Routing review from last update" : "Routing conflicts to review",
                           trailing: "\(conflicts.count)")
            Text("These items interact with existing PCB copper. The update does not move parts or delete routed traces.")
                .font(.system(size: 10.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(conflicts) { conflict in
                conflictRow(conflict)
            }
        }
    }

    private func conflictRow(_ conflict: ECADSyncConflict) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    PSBadge(text: conflictKindTitle(conflict.kind), color: .orange)
                    if let net = conflict.netName {
                        Text(net).font(.system(size: 11, weight: .semibold, design: .monospaced))
                    }
                }
                Text(conflict.message)
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let id = conflict.componentID {
                PSIconButton(icon: AppWorkspace.schematic.icon, title: "Show in Schematic") {
                    dismiss()
                    model.showComponentInSchematic(id)
                }
                PSIconButton(icon: AppWorkspace.pcb.icon, title: "Show in PCB") {
                    dismiss()
                    model.showComponentInPCB(id)
                }
            } else if let net = conflict.netName, model.ecad.nets[net] != nil {
                PSIconButton(icon: AppWorkspace.pcb.icon, title: "Show in PCB") {
                    dismiss()
                    model.revealEditor(.pcb)
                    model.selectNet(net)
                }
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.orange.opacity(0.35), lineWidth: 0.5))
    }

    private func conflictKindTitle(_ kind: ECADSyncConflictKind) -> String {
        switch kind {
        case .footprintChange: return "Footprint"
        case .netChange: return "Net"
        case .staleConnection: return "Connection"
        }
    }

    // MARK: Components

    private var componentSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PSSectionTitle(title: "Components", trailing: "\(plan.componentChangeCount)")
            if plan.componentChangeCount == 0 {
                Text("No component changes.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !plan.addedComponents.isEmpty {
                changeGroupTitle("Added", count: plan.addedComponents.count, color: PSColor.success)
                ForEach(plan.addedComponents) { componentRow($0, color: PSColor.success) }
            }
            if !plan.removedComponents.isEmpty {
                changeGroupTitle("Removed", count: plan.removedComponents.count, color: PSColor.danger)
                ForEach(plan.removedComponents) { componentRow($0, color: PSColor.danger) }
            }
            if !plan.modifiedComponents.isEmpty {
                changeGroupTitle("Modified", count: plan.modifiedComponents.count, color: .orange)
                ForEach(plan.modifiedComponents) { componentRow($0, color: .orange) }
            }
        }
    }

    private func componentRow(_ change: ECADSyncComponentChange, color: Color) -> some View {
        let exists = model.ecad.components.contains { $0.id == change.id }
        return HStack(alignment: .top, spacing: 8) {
            Circle().fill(color).frame(width: 6, height: 6).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(change.designator)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    Text(change.value).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    if change.footprintChanged {
                        PSBadge(text: "Footprint changed", color: .orange)
                    }
                }
                if !change.notes.isEmpty {
                    Text(change.notes.joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if exists {
                PSIconButton(icon: AppWorkspace.schematic.icon, title: "Show in Schematic") {
                    dismiss()
                    model.showComponentInSchematic(change.id)
                }
                PSIconButton(icon: AppWorkspace.pcb.icon, title: "Show in PCB") {
                    dismiss()
                    model.showComponentInPCB(change.id)
                }
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }

    // MARK: Nets

    private var netSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            PSSectionTitle(title: "Nets", trailing: "\(plan.netChangeCount)")
            if plan.netChangeCount == 0 {
                Text("No net changes.").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if !plan.addedNets.isEmpty {
                changeGroupTitle("Added", count: plan.addedNets.count, color: PSColor.success)
                ForEach(plan.addedNets) { netRow($0, color: PSColor.success, exists: true) }
            }
            if !plan.removedNets.isEmpty {
                changeGroupTitle("Removed", count: plan.removedNets.count, color: PSColor.danger)
                ForEach(plan.removedNets) { netRow($0, color: PSColor.danger, exists: false) }
            }
            if !plan.changedNets.isEmpty {
                changeGroupTitle("Changed", count: plan.changedNets.count, color: .orange)
                ForEach(plan.changedNets) { net in
                    netRow(net, color: .orange, exists: model.ecad.nets[net.name] != nil)
                }
            }
        }
    }

    private func netRow(_ change: ECADSyncNetChange, color: Color, exists: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(color).frame(width: 6, height: 6).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(change.name)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .lineLimit(1).truncationMode(.middle)
                    Text("\(model.ecad.nets[change.name]?.pins.count ?? 0) pin\(model.ecad.nets[change.name]?.pins.count == 1 ? "" : "s")")
                        .font(.system(size: 10)).foregroundStyle(.tertiary)
                }
                let added = change.addedPins.map(pinLabel).sorted()
                let removed = change.removedPins.map(pinLabel).sorted()
                if added.isEmpty && removed.isEmpty {
                    Text("Net membership changed.").font(.system(size: 10.5)).foregroundStyle(.secondary)
                } else {
                    if !added.isEmpty {
                        Text("+ " + added.joined(separator: ", "))
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(PSColor.success)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !removed.isEmpty {
                        Text("− " + removed.joined(separator: ", "))
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(PSColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 6)
            if exists {
                PSIconButton(icon: AppWorkspace.pcb.icon, title: "Probe net on PCB") {
                    dismiss()
                    model.revealEditor(.pcb)
                    model.selectNet(change.name)
                }
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 6)
        .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
    }

    private func pinLabel(_ pin: PinReference) -> String {
        let designator = model.ecad.components.first(where: { $0.id == pin.componentID })?.designator ?? "?"
        return "\(designator).\(pin.pinNumber)"
    }

    private func changeGroupTitle(_ title: String, count: Int, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold)).tracking(0.4)
                .foregroundStyle(.secondary)
            Text("\(count)").font(.system(size: 9.5)).foregroundStyle(.tertiary)
        }
        .padding(.top, 2)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            if hasChanges {
                Text(footerSummary)
                    .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(postApply ? "Close" : "Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            if hasChanges {
                Button("Update PCB") { model.applySyncToPCB() }
                    .keyboardShortcut(.defaultAction)
            } else if !conflicts.isEmpty {
                Button("Open PCB") {
                    dismiss()
                    model.revealEditor(.pcb)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .controlSize(.regular)
        .padding(.horizontal, 14).frame(height: 46)
        .background(Color(nsColor: PSColor.toolbar))
    }

    private var footerSummary: String {
        var parts: [String] = []
        if plan.componentChangeCount > 0 {
            parts.append("\(plan.componentChangeCount) component change\(plan.componentChangeCount == 1 ? "" : "s")")
        }
        if plan.netChangeCount > 0 {
            parts.append("\(plan.netChangeCount) net change\(plan.netChangeCount == 1 ? "" : "s")")
        }
        if !plan.conflicts.isEmpty {
            parts.append("\(plan.conflicts.count) conflict\(plan.conflicts.count == 1 ? "" : "s")")
        }
        return "Preserves placement and routing · " + parts.joined(separator: " · ")
    }
}
