import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct CircuitMakerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = Workspace()

    var body: some Scene {
        WindowGroup("CircuitMaker") {
            Group {
                if model.showingWelcome {
                    WelcomeView(model: model)
                } else {
                    AppShellView(model: model)
                }
            }
            .frame(minWidth: 1120, minHeight: 660)
        }
        .defaultSize(width: 1440, height: 900)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Welcome to CircuitMaker") { model.showWelcome() }
                Divider()
            }
            CommandGroup(replacing: .newItem) {
                Menu("New Project") {
                    Button("Blank project") { model.newBlank() }
                    Divider()
                    ForEach(Example.allCases) { example in
                        Button(example.rawValue) { model.new(example) }
                    }
                }.keyboardShortcut("n")
                Button("Open Sketch Folder…") { model.open() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save Project") { model.save() }.keyboardShortcut("s")
            }
            CommandMenu("Workspace") {
                ForEach(Array(AppWorkspace.primaryWorkspaces.enumerated()), id: \.element) { index, workspace in
                    if workspace != .simulation || model.canSimulate {
                        Button {
                            openWorkspace(workspace)
                        } label: {
                            Label(workspace.title,
                                  systemImage: model.shell.workspace == workspace ? "checkmark" : workspace.icon)
                        }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command])
                    }
                }
                Button("Library") { model.showLibraryDocument() }
                Divider()
                Button("Close Active Document Tab") { model.shell.closeDocument(model.shell.activeDocument) }
                    .disabled(!model.shell.canCloseDocument(model.shell.activeDocument))
                Divider()
                Button(model.shell.ribbonVisible ? "Hide Ribbon" : "Show Ribbon") {
                    model.shell.toggleRibbon()
                }
                .keyboardShortcut("r", modifiers: [.command, .option])
                Divider()
                Button("Review Schematic → PCB Changes…") { model.showingSyncReview = true }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Update PCB from Schematic") { model.applySyncToPCB() }
                    .disabled(!model.syncPlan.hasLogicalChanges)
                Divider()
                ForEach(DetachedEditorKind.allCases) { kind in
                    Button(model.shell.isDetached(kind) ? "Attach \(kind.title) to Workspace"
                                                         : "Detach \(kind.title) to Window") {
                        model.toggleDetached(kind)
                    }
                }
                Divider()
                ForEach(PanelKind.allCases) { panel in
                    Button("Toggle \(panel.title)") { model.shell.togglePanel(panel) }
                }
                Divider()
                Button("Command Palette…") { model.shell.paletteVisible = true }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("Reset Toolbar Sections") { model.shell.resetToolbar() }
            }
            CommandMenu("Circuit") {
                Button("Check Schematic…") { model.checkSchematic() }
                Divider()
                Button("Open Component Builder…") { model.editComponent() }
                Button("Import KiCad or SnapEDA…") {
                    if let def = model.importCAD() { model.editComponent(def) }
                }
                Button("Import Component Package…") { model.importComponentPackage() }
                Divider()
                Button("Undo Circuit Edit") { model.undo() }.disabled(!model.canUndo)
                Button("Redo Circuit Edit") { model.redo() }.disabled(!model.canRedo)
                Divider()
                Button("Rotate Selection") { model.rotateSelection() }.disabled(model.selection == nil)
                Button("Duplicate Component") { model.duplicateSelection() }
                    .keyboardShortcut("d", modifiers: [.command])
                    .disabled(!model.circuit.parts.contains(where: { $0.id == model.selection && $0.kind != .uno }))
                Button("Delete Selection") { model.deleteSelection() }.disabled(model.selection == nil)
            }
            if model.canSimulate {
                CommandMenu("Simulation") {
                    Button("Run") { model.run() }
                        .keyboardShortcut("r", modifiers: [.command, .shift])
                        .disabled(!model.canSimulate || model.state == "Compiling")
                    Button("Pause") { model.pause() }.disabled(model.state != "Running")
                    Button("Resume") { model.resume() }.disabled(model.state != "Paused")
                    Button("Stop") { model.stop() }
                    Button("Reset") { model.run() }.disabled(!model.canSimulate || model.state == "Compiling")
                    Divider()
                    Button(model.simulationProbeVisible ? "Hide Live Probe" : "Show Live Probe") {
                        if !model.simulationProbeVisible && model.shell.workspace != .simulation {
                            model.openWorkspace(.simulation)
                        }
                        model.simulationProbeVisible.toggle()
                    }
                    .disabled(!model.canSimulate)
                    Button("Waveforms") { model.showBottomTab(.waveforms) }
                        .disabled(!model.canSimulate)
                    Button("Simulation Log") { model.showBottomTab(.simulation) }
                        .disabled(!model.canSimulate)
                    Button("Serial Monitor") { model.showBottomTab(.serial) }
                        .disabled(!model.canSimulate)
                }
            }
        }
        Settings { ToolchainSettings(model: model) }
    }

    private func openWorkspace(_ workspace: AppWorkspace) {
        model.openWorkspace(workspace)
    }
}

struct ToolchainSettings: View {
    @ObservedObject var model: Workspace
    @AppStorage("soundEnabled") private var soundEnabled = false
    @AppStorage("ngspicePath") private var ngspicePath = ""
    var body: some View {
        Form {
            Section("Arduino Toolchain") {
                Text(model.toolStatus)
                Text("Install Arduino CLI \(Toolchain.version) and the Arduino AVR core for Uno into Application Support.")
                    .font(.caption).foregroundStyle(.secondary)
                if let update = model.installUpdate {
                    Text(update.stage).font(.headline)
                    if model.installing {
                        if let fraction = update.fraction {
                            ProgressView(value: fraction)
                            Text("\(Int(fraction * 100))%").font(.caption.monospacedDigit())
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    Text(update.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack {
                    Button(model.toolStatus == "Installation failed" || model.toolStatus == "Installation cancelled" ? "Retry Installation" : "Install Toolchain") {
                        model.install()
                    }.disabled(model.installing)
                    Button("Use Existing CLI…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        panel.canChooseFiles = true
                        panel.message = "Select the extracted arduino-cli executable."
                        panel.prompt = "Use CLI"
                        if panel.runModal() == .OK, let url = panel.url {
                            model.install(existingCLI: url)
                        }
                    }.disabled(model.installing)
                    if model.installing { Button("Cancel") { model.cancelInstall() } }
                }
                if !model.installLog.isEmpty {
                    DisclosureGroup("Installation log") {
                        ScrollView {
                            Text(model.installLog).font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 120)
                    }
                }
            }
            Section("Simulation") {
                Toggle("Enable buzzer audio", isOn: $soundEnabled)
            }
            Section("Component Simulation") {
                Text(SpiceWorker.executable?.path ?? "ngspice is not configured")
                    .font(.caption).textSelection(.enabled)
                HStack {
                    Button("Choose ngspice…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = false
                        panel.message = "Select the ngspice executable."
                        if panel.runModal() == .OK, let url = panel.url,
                           FileManager.default.isExecutableFile(atPath: url.path) {
                            ngspicePath = url.path
                        }
                    }
                    Button("Clear Selection") { ngspicePath = "" }.disabled(ngspicePath.isEmpty)
                }
                Text("SPICE models use ngspice for DC operating points. Install ngspice separately or select an existing installation.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped).frame(width: 500, height: 440)
    }
}
