# CircuitMaker

A native macOS Arduino workspace and educational circuit simulator. The app
targets macOS 14 and runs Uno firmware through AVR8js inside JavaScriptCore.

The workspace also includes a linked schematic and PCB editor with two- or
four-layer boards, rule-aware net classes, manufacturing design-rule checks,
pours, a grid autorouter, 3D preview and fabrication export. See
[Components, schematics and PCB design](COMPONENTS_AND_PCB.md) for the
builder, simulation, and fabrication workflows.

The shell follows a Fusion Electronics-style workflow: document tabs for open
documents, a workspace switcher, a contextual ribbon per workspace, a
hierarchical design browser, a selection inspector and an output panel.

## Build

Install Xcode or its command line tools, then run

```sh
swift run CircuitMaker
```

SwiftPM resolves CodeEditSourceEditor and CodeEditLanguages from GitHub on the
first build. To build without fetching those packages, use the included AppKit
editor instead.

```sh
CIRCUITMAKER_APPKIT_EDITOR=1 swift run CircuitMaker
```

The AVR JavaScript bundle is checked in. To change the bridge, install Node.js
and run `npm ci` followed by `npm run build`. Commit the regenerated bundle
alongside changes to the TypeScript source.

## First run

1. Open Settings and click **Install Toolchain**. This downloads Arduino CLI
   and the pinned Arduino AVR core into Application Support.
2. Start with the included Blink project or choose another example from New.
3. Select Run to compile and execute the sketch. Use Wire to connect pins,
   Select to move parts, and Interact to press buttons.
4. Save to create an ordinary Arduino sketch folder. Circuit metadata lives
   in `.circuitmaker/circuit.json`.

## Workspaces and navigation

- The top row holds project controls and document tabs (Project, Schematic,
  PCB, 3D PCB, Simulation, Library). Tabs show an unsaved dot and persist
  across launches; the Project tab is pinned. Drag tabs to reorder them (or use
  the tab context menu) and close a tab from its close button or **Workspace >
  Close Active Document Tab**. A dot on the Library tab also shows local
  library updates since it was last viewed.
- The second row switches workspaces: Electronics Design, Schematic, PCB
  Layout, 3D PCB and Simulation (⌘1–⌘5), alongside quick undo/redo, simulation
  and panel controls. Library opens as a document workspace from the Libraries
  browser section or **Workspace > Library**. Switching workspace stays in the
  main window; detach Schematic or PCB from the ribbon, Command Palette, or
  Workspace menu for a separate window.
- The contextual ribbon (⌥⌘R to show or hide) holds the commands for the active
  workspace: placement, routing, checks, view, transfer, simulation and export.
  ⌘K opens the command palette for workspaces, document tabs, tools, checks,
  sync and export commands.
- The **Design Browser** on the left is the design tree: Project, Electronics
  Design, Schematics, PCB Layouts (layers, components and nets), Components,
  Libraries, Manufacturing, Simulation and Firmware. Right-click rows for
  open, rename, place, probe, visibility and inspect actions; disclosure state
  persists.
- The inspector on the right shows properties or rules for the selection and
  workspace. The bottom output panel provides Console, ERC, DRC, Simulation
  log, Serial, Waveforms, Manufacturing and Build. The status bar shows the
  active workspace, project, save state, tool/coordinates and simulation state.

## Schematic → PCB synchronization

Logical schematic edits (components, values, footprints, pin mappings, sheets
and nets) are compared against the last synchronized baseline. The PCB Layout
workspace shows a pending-sync banner and ribbon badge while changes are
waiting. Choose **Review** (⇧⌘U from anywhere) to list added, removed and
modified components and nets, including conflicts such as footprint changes on
routed parts, net changes on routed copper, and stale trace connections.
**Update PCB from Schematic** keeps all placements, traces, vias and pours,
detaches stale logical pin links so airwires and DRC stay accurate, and records
the update as one undoable edit when copper metadata changes. Routing conflicts
from the last update stay visible in the PCB workspace until the next sync.

## Circuit editing

- Drag components from the Libraries section of the Design Browser (or the
  Library document workspace) onto the canvas, or click a component to place
  it near the center of the visible workspace.
- Click a pin to start wiring, then click another pin or breadboard hole.
  Press Escape to cancel.
- Select a wire and drag its handles to adjust the route. Right-click it to
  change its color, reconnect an endpoint, restore automatic routing, or delete it.
- Right-click components for inspection, rotation, duplication, and deletion.
  Grid snapping can be toggled in the canvas toolbar. Use Pan or pinch to
  navigate and zoom.
- Toolchain installation shows its current stage and available download
  progress in the workspace. Settings includes the installation log, cancel,
  and retry controls.

The simulator uses a simplified resistive DC model with approximate LED
behavior. Breadboard rows and rails are connected internally. It does not
model transients or guarantee electrical safety. Buzzer audio is optional
in Settings.

## Verification

```sh
node --test engine/bridge.test.cjs
CIRCUITMAKER_APPKIT_EDITOR=1 swift test
```

The Swift test command verifies the dependency-free editor configuration.
Omit `CIRCUITMAKER_APPKIT_EDITOR=1` if the CodeEdit packages are resolved. The
suites cover ECAD models, rules, DRC, sync, the shell workflow models and the
ECAD editors.

## Packaging

Run `bash scripts/package-app.sh` to produce a universal app under
`dist/CircuitMaker.app`. The default signature is ad hoc. Set
`SIGNING_IDENTITY` to a Developer ID identity for a distribution build.
Before distributing, collect the resolved dependency licenses, verify
the universal build on both architectures, and notarize the signed app
using Apple's notarization tools and your own credentials.

## Current limitations

- Uno only. Physical USB uploads are outside this version.
- Circuit simulation is approximate. Breadboard placement snaps nearby
  terminals to holes and does not enforce physical package footprints.
- Only source files at the sketch folder root are edited. Additional files in
  an imported sketch remain on disk, but are not yet included in build staging.
- Compiler diagnostics open the corresponding file and show the line number.
- The CodeEdit configuration requires network access for SwiftPM resolution.
  The AppKit fallback can be built independently.
- Release signing and notarization require your Apple Developer credentials.
