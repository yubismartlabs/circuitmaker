import AppKit
import SwiftUI

/// Owns native AppKit windows for detached Schematic and PCB editors. Each editor has at most
/// one window; both integrated and detached hosts share the same `Workspace`-owned state and
/// `ECADProjectStore`, so selection, zoom, and undo history carry across.
@MainActor final class DetachedWindowManager: NSObject, NSWindowDelegate {
    private weak var model: Workspace?
    private var windows: [DetachedEditorKind: NSWindow] = [:]
    private var programmaticClose: Set<String> = []

    func attach(model: Workspace) {
        self.model = model
    }

    func show(_ kind: DetachedEditorKind, model: Workspace) {
        self.model = model
        if let existing = windows[kind] {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let root: AnyView
        switch kind {
        case .schematic: root = AnyView(DetachedSchematicView(model: model))
        case .pcb: root = AnyView(DetachedPCBView(model: model))
        }
        let controller = NSHostingController(rootView: root)
        let window = NSWindow(contentViewController: controller)
        window.title = title(for: kind, model: model)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.toolbarStyle = .unifiedCompact
        window.isReleasedWhenClosed = false
        window.minSize = kind == .schematic ? NSSize(width: 920, height: 560) : NSSize(width: 1020, height: 640)
        window.setContentSize(NSSize(width: kind == .schematic ? 1200 : 1320, height: kind == .schematic ? 780 : 840))
        window.delegate = self
        let frameName = "CircuitMaker.Detached." + kind.rawValue
        window.setFrameAutosaveName(frameName)
        if !window.setFrameUsingName(frameName) {
            window.center()
        }
        ensureOnScreen(window)
        windows[kind] = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close(_ kind: DetachedEditorKind) {
        guard let window = windows[kind] else { return }
        programmaticClose.insert(kind.rawValue)
        window.close()
        windows.removeValue(forKey: kind)
        programmaticClose.remove(kind.rawValue)
    }

    func bringForward(_ kind: DetachedEditorKind) {
        guard let window = windows[kind] else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    func syncTitles() {
        guard let model else { return }
        for (kind, window) in windows {
            window.title = title(for: kind, model: model)
        }
    }

    private func title(for kind: DetachedEditorKind, model: Workspace) -> String {
        "\(kind.title) — \(model.name)"
    }

    /// Saved frames can reference a display that is no longer attached; recenter in that case.
    private func ensureOnScreen(_ window: NSWindow) {
        let frame = window.frame
        let visible = NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(frame)
            return overlap.width >= 120 && overlap.height >= 80
        }
        if !visible {
            if let screen = NSScreen.main ?? NSScreen.screens.first {
                let v = screen.visibleFrame
                let size = NSSize(width: min(frame.width, v.width - 40), height: min(frame.height, v.height - 40))
                let origin = NSPoint(x: v.midX - size.width / 2, y: v.midY - size.height / 2)
                window.setFrame(NSRect(origin: origin, size: size), display: false)
            } else {
                window.center()
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let kind = windows.first(where: { $0.value === window })?.key else { return }
        windows.removeValue(forKey: kind)
        if !programmaticClose.contains(kind.rawValue) {
            model?.shell.setDetached(kind, false)
            switch kind {
            case .schematic: model?.schematic.status = "Schematic reattached to workspace"
            case .pcb: model?.pcb.status = "PCB layout reattached to workspace"
            }
        }
    }
}

/// Placeholder rendered in the integrated workspace while the editor lives in its own window.
struct DetachedEditorPlaceholder: View {
    @ObservedObject var model: Workspace
    let kind: DetachedEditorKind
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.system(size: 38, weight: .light)).foregroundStyle(.secondary)
            Text("\(kind.title) is open in a separate window")
                .font(.system(size: 14, weight: .semibold))
            Text("The detached window shares this project's document, selection, zoom, and undo history.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
            HStack(spacing: 8) {
                Button("Bring Forward") { model.detachedWindows.bringForward(kind) }
                Button("Attach to Workspace") { model.attach(kind) }
                    .buttonStyle(.borderedProminent)
            }.controlSize(.regular)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: PSColor.canvas))
    }
}
