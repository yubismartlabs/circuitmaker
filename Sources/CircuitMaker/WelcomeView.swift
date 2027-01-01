import SwiftUI
import AppKit

/// Fusion-style start page shown at launch and from the Home button. Blank
/// projects remain truly empty; templates are an explicit choice.
struct WelcomeView: View {
    @ObservedObject var model: Workspace

    private let templateColumns = [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 14)]

    var body: some View {
        ZStack {
            welcomeBackground
            VStack(spacing: 0) {
                header
                PSHairline()
                HStack(alignment: .top, spacing: 0) {
                    startSidebar
                        .frame(width: 316)
                        .frame(maxHeight: .infinity, alignment: .top)
                    PSVHairline()
                    templateArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(minWidth: 1120, minHeight: 660)
        .background(Color(nsColor: PSColor.window))
        .background(WindowAccessor { window in
            window.title = "CircuitMaker"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            window.isMovableByWindowBackground = false
            window.tabbingMode = .disallowed
        })
        .alert("CircuitMaker", isPresented: Binding(get: { model.error != nil },
                                                    set: { if !$0 { model.error = nil } })) {
            Button("OK") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }

    private var welcomeBackground: some View {
        LinearGradient(colors: [
            Color(nsColor: PSColor.canvas),
            Color(nsColor: PSColor.window)
        ], startPoint: .topLeading, endPoint: .bottomTrailing)
            .ignoresSafeArea()
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.72)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("CircuitMaker")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                Text("Electronics design, simulation and PCB")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text("Native macOS ECAD")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Color(nsColor: PSColor.well), in: Capsule())
        }
        .padding(.leading, 80)
        .padding(.trailing, 18)
        .frame(height: 54)
        .background(Color(nsColor: PSColor.toolbar).opacity(0.92))
    }

    // MARK: - Start column

    private var startSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("START")
                .font(.system(size: 9, weight: .semibold)).tracking(0.7)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 9)
            VStack(spacing: 8) {
                WelcomeActionButton(
                    title: "New Blank Project",
                    subtitle: "Empty circuit and sketch",
                    icon: "plus.square.on.square",
                    prominent: true
                ) { model.newBlank() }
                WelcomeActionButton(
                    title: "Open Project…",
                    subtitle: "Open an Arduino sketch folder",
                    icon: "folder"
                ) { model.open() }
            }
            .padding(.horizontal, 18)

            PSHairline()
                .padding(.top, 20)
                .padding(.bottom, 4)

            HStack(spacing: 6) {
                Text("RECENT PROJECTS")
                    .font(.system(size: 9, weight: .semibold)).tracking(0.7)
                    .foregroundStyle(.tertiary)
                Spacer()
                if !model.shell.recentProjects.isEmpty {
                    Text("\(model.shell.recentProjects.count)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 7)

            if model.shell.recentProjects.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Image(systemName: "clock")
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text("No recent projects")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Projects you create or open will appear here for quick access.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 18).padding(.top, 10)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.shell.recentProjects) { recent in
                            WelcomeRecentRow(recent: recent,
                                             displayPath: abbreviatedPath(recent.path)) {
                                model.openRecent(recent)
                            } onRemove: {
                                model.shell.removeRecentProject(recent)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 14)
                }
            }
            Spacer(minLength: 0)
        }
        .background(Color(nsColor: PSColor.panel).opacity(0.72))
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    // MARK: - Templates

    private var templateArea: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Start designing")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                    Text("Create a blank project and add only the parts you need, or begin with a ready-to-run Arduino example.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 620, alignment: .leading)
                    HStack(spacing: 6) {
                        WelcomeFeatureBadge(icon: AppWorkspace.design.icon, title: "Electronics")
                        WelcomeFeatureBadge(icon: AppWorkspace.schematic.icon, title: "Schematic")
                        WelcomeFeatureBadge(icon: AppWorkspace.pcb.icon, title: "PCB")
                        WelcomeFeatureBadge(icon: AppWorkspace.board3D.icon, title: "3D PCB")
                    }
                    .padding(.top, 3)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Templates")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("\(Example.allCases.count) starter projects")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                    LazyVGrid(columns: templateColumns, spacing: 14) {
                        ForEach(Example.allCases) { example in
                            WelcomeTemplateCard(example: example) {
                                model.new(example)
                            }
                        }
                    }
                }

                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Text("New blank projects start with an empty circuit — no Arduino Uno is added until you place one from the Library. Simulation becomes available when the circuit contains supported components.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: PSColor.panel), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9)
                    .stroke(Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            }
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Pieces

private struct WelcomeActionButton: View {
    let title: String
    let subtitle: String
    let icon: String
    var prominent = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(prominent ? Color.white.opacity(0.82) : Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(prominent ? Color.white : Color.primary.opacity(0.88))
            .padding(.horizontal, 11).frame(height: 46)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                prominent
                    ? AnyShapeStyle(Color.accentColor.opacity(hovered ? 1 : 0.92))
                    : AnyShapeStyle(hovered ? Color(nsColor: PSColor.hover) : Color(nsColor: PSColor.panelRaised)),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(prominent ? Color.clear : Color(nsColor: PSColor.hairline), lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
    }
}

private struct WelcomeRecentRow: View {
    let recent: RecentProject
    let displayPath: String
    let open: () -> Void
    let onRemove: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(recent.name)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1).truncationMode(.middle)
                    Text(displayPath)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 2)
                Text(recent.lastOpened, style: .relative)
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(hovered ? Color(nsColor: PSColor.hover) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu {
            Button("Open") { open() }
            Button("Remove from Recents") { onRemove() }
        }
        .help("Open \(displayPath)")
    }
}

private struct WelcomeFeatureBadge: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 9.5, weight: .medium))
            Text(title).font(.system(size: 10, weight: .medium))
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color(nsColor: PSColor.well), in: Capsule())
    }
}

private struct WelcomeTemplateCard: View {
    let example: Example
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .top) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.accentColor.opacity(0.13))
                        Image(systemName: example.icon)
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .frame(width: 36, height: 36)
                    Spacer(minLength: 4)
                    PSBadge(text: "Example", color: .secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(example.rawValue)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(example.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(3)
                }
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Text("Open template")
                        .font(.system(size: 10.5, weight: .medium))
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(Color.accentColor)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 146, maxHeight: 146, alignment: .topLeading)
            .background(Color(nsColor: PSColor.panelRaised), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11)
                .stroke(hovered ? Color.accentColor.opacity(0.55) : Color(nsColor: PSColor.hairline),
                        lineWidth: hovered ? 1 : 0.5))
            .shadow(color: Color.black.opacity(hovered ? 0.10 : 0.04), radius: hovered ? 9 : 4, x: 0, y: 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.12), value: hovered)
        .accessibilityLabel("\(example.rawValue) template")
        .accessibilityHint(example.subtitle)
    }
}
