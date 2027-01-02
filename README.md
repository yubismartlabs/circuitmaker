# CircuitMaker

A native macOS Arduino workspace and educational circuit simulator. The app
targets macOS 14 and runs Uno firmware through AVR8js inside JavaScriptCore.

The workspace also includes a linked schematic and PCB editor with two- or
four-layer boards, rule-aware net classes, manufacturing design-rule checks,
pours, a grid autorouter, 3D preview and fabrication export. See
[Components, schematics and PCB design](COMPONENTS_AND_PCB.md) for the
builder, simulation, and fabrication workflows.

The shell follows a Fusion Electronics-style workflow: a single title bar with
project controls and document tabs (the only navigation path between
workspaces), one contextual ribbon per workspace, a hierarchical design browser,
a selection inspector, an output panel and one shared status bar. A start page
on launch offers a blank project, Open, recent projects and ready-to-run
templates.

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
2. From the welcome page, start a **New Blank Project** (an empty circuit and
   empty sketch), open a sketch folder, reopen a recent project, or choose a
   template such as Blink.
3. Add the parts you need from the Libraries browser, then select Run to
   compile and execute the sketch. Use Wire to connect pins, Select to move
   parts, and Interact to press buttons.
4. Save to create an ordinary Arduino sketch folder. Circuit metadata lives
   in `.circuitmaker/circuit.json`.

## Workspaces and navigation

- The top row holds project controls and the document tabs (Project, Schematic,
  PCB, 3D PCB, Simulation, Library). These tabs are the single navigation path
  between workspaces. Tabs show an unsaved dot and persist across launches;
  the Project tab is pinned. Drag tabs to reorder them (or use the tab context
  menu) and close a tab from its close button or **Workspace > Close Active
  Document Tab**. The Home button returns to the welcome page. A dot on the
  Library tab also shows local library updates since it was last viewed.
- The right side of the title bar holds the global utilities: the Command
  Palette (⌘K), the panel/layout menu (show or hide browser, inspector and
  output panels; customize the ribbon) and the ribbon collapse control. There is
  no second quick-toolbar row. **Workspace** menu shortcuts (⌘1–⌘5),
  **Workspace > Library**, and the Command Palette open the same document tabs.
  Switching workspace stays in the main window; detach Schematic or PCB from the
  ribbon, Command Palette, or Workspace menu for a separate window.
- The contextual ribbon (⌥⌘R to show or hide) holds all workspace commands:
  placement, routing, checking, undo/redo, view, transfer, simulation and
  export. Command groups can be hidden with **Customize Ribbon**; workspace
  navigation stays in the document tabs.
- The **Design Browser** on the left is the design tree: Project, Schematics,
  PCB Layouts (layers, components and nets), Components, Libraries,
  Manufacturing, Simulation and Firmware. Only Project and Schematics start
  expanded; other sections open on demand and disclosure state persists.
  Right-click rows for open, rename, place, probe, visibility and inspect
  actions.
- **Simulation is available only when the circuit contains supported
  components.** New projects are truly blank; examples and saved projects with
  built-in parts or custom components that define a script or SPICE model can
  simulate. When a circuit has no simulatable components, the Simulation
  document tab, workspace in menus and the Command Palette, ribbon controls,
  browser section, bottom-panel simulation tabs and Run actions are hidden or
  unavailable. A circuit with an unsupported component explains why
  simulation is unavailable and suggests adding a script or SPICE model.
- The inspector on the right shows properties or rules for the selection and
  workspace. The bottom output panel provides Console, ERC, DRC, Manufacturing
  and Build, plus Simulation log, Serial and Waveforms when simulation is
  available. One status bar along the bottom shows the active workspace,
  project, save state, a contextual tool hint or editor status, live counts and
  simulation state. Integrated workspaces no longer add duplicate local status
  strips; detached Schematic/PCB windows keep their own context and status bars.
- The Library document opens with the Design Browser, Inspector and output
  panels hidden by default so its own list and detail panes use the full window.
  Panels stay available from the title bar menu and each workspace remembers
  its own panel layout. The output panel can also be collapsed from its tab bar.
- Empty workspaces show a centered start prompt with direct actions: place a
  part on the circuit and schematic canvases, place unplaced schematic
  components on the PCB, or jump back to the schematic/PCB from 3D when nothing
  is placed yet. Prompts disappear as soon as content exists.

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
  Grid snapping can be toggled from the ribbon View menu. Use Pan or pinch to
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
