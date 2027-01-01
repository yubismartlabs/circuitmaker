# CircuitMaker Fusion-Style Workflow Redesign

This document is the implementation plan for reshaping CircuitMaker's UI and workflow around
Autodesk Fusion Electronics conventions while keeping CircuitMaker's native macOS architecture
(SwiftUI + AppKit), ECAD engine, firmware toolchain, breadboard simulation, component library,
and manufacturing pipeline intact.

## 1. Principles

- **One project, many views.** A project owns one canonical `ECADDocument` (`ECADProjectStore`)
  plus the legacy Arduino circuit/firmware document. Schematic, PCB, 3D, and manufacturing views
  are workspaces over that data, never separate copies.
- **Document tabs as the single navigation path.** The top of the window identifies *what*
  is open and *how* it is being edited (document tabs for Project, Schematic, PCB, 3D PCB,
  Simulation and Library). Duplicate toolbar/browser/ribbon workspace switchers are removed.
  Switching workspace never leaves the main window unless the user explicitly detaches
  Schematic or PCB.
- **Welcome start page.** Launch opens a Fusion-style start page with New Blank Project,
  Open, recent projects and explicit templates. Blank projects have an empty circuit and empty
  sketch; templates remain available as starting points.
- **Contextual ribbon, not a dashboard.** Commands are grouped by the active workspace and are
  only shown when they apply. Every command performs real work; disabled commands state why.
- **Browser is the design tree.** The left panel is one expandable hierarchy of the real project
  (Project, Schematics, PCB Layouts, Components, Libraries, Manufacturing, Simulation,
  Firmware), with context menus for open/rename/place/visibility/inspect actions. Simulation
  appears only when the circuit contains components the simulator can run.
- **Explicit schematic → PCB synchronization.** Logical edits (components, values, footprints,
  nets) are compared against the last synchronized baseline. The PCB workspace surfaces pending
  changes and conflicts, and applies them with an explicit review step that preserves placement
  and routing.
- **Native macOS visual language.** Compact typography, hairline separators, dynamic light/dark
  tokens, resizable/collapsible panels, no web/SaaS styling.

## 2. Navigation Structure

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ [traffic lights]  Project ▾  Open  Save │ Document tabs: Project • Schematic  │  Row 1 (38 pt)
│                                           PCB • 3D PCB • Library  +          │
├──────────────────────────────────────────────────────────────────────────────┤
│ Edit/Simulation/Commands/View tools   Panels ⌘K   (no duplicate switcher)    │  Row 2 (34 pt)
├──────────────────────────────────────────────────────────────────────────────┤
│ Contextual ribbon: grouped commands for the active workspace                 │  Row 3 (54 pt, collapsible)
├──────────────┬───────────────────────────────────────────────┬───────────────┤
│ Browser      │                                               │ Inspector     │
│ (hierarchical│              Canvas / Workspace               │ (selection,   │
│  design tree)│                                               │  rules, sync) │
│              ├───────────────────────────────────────────────┤               │
│              │ Output panel (Console, ERC, DRC, Sim, Serial, │               │
│              │ Waveforms, Manufacturing, Build)              │               │
├──────────────┴───────────────────────────────────────────────┴───────────────┤
│ Status bar: workspace · project · save state · coordinates/tool · sim state  │
└──────────────────────────────────────────────────────────────────────────────┘
```

### Document tabs

| Document | Workspace | Dirty state |
|---|---|---|
| Project (Electronics Design) | Electronics Design | project has unsaved changes |
| Schematic | Schematic | project has unsaved changes |
| PCB Layout | PCB Layout | project has unsaved changes |
| 3D PCB | 3D PCB | project has unsaved changes |
| Simulation | Simulation (when circuit can simulate) | project has unsaved changes |
| Library | Library | local library / project changes |

- Opening a document appends it to the tab strip (if not already open) and activates it.
- Closing a tab removes it; the Project tab is pinned as the root and closing the active tab
  activates its neighbour. Open tabs and the active workspace persist across launches.
- Tabs show a dirty dot and a close button; the project tab title tracks the project name.
- Detached Schematic/PCB windows remain optional and share the same document, selection, camera,
  and undo history.

### Workspaces

1. **Electronics Design** — breadboard/circuit + firmware split view, component placement,
   legacy PCB toggle, and simulation run controls when the circuit can simulate.
2. **Schematic** — schematic canvas, sheets, wiring, annotations, ERC.
3. **PCB Layout** — board canvas, placement, interactive routing, autoroute, pours, outline,
   keepouts, dimensions, DRC, sync review.
4. **3D PCB** — SceneKit board view, camera modes (orbit/pan/zoom), section view, visibility,
   enclosure, export.
5. **Simulation** — live circuit canvas, run controls, probe overlay, waveforms, serial monitor.
6. **Library** (document workspace, not in `primaryWorkspaces`) — searchable built-in/custom
   library with part details, placement, and Component Builder integration.

Simulation navigation, controls and actions are gated by `Circuit.simulationEligibility`:
built-in parts and custom components with a non-empty script or SPICE binding are supported;
breadboards are ignored for eligibility; empty circuits and unsupported components hide the
Simulation workspace, tab, menus, browser section, bottom-panel simulation tabs and commands.

## 3. Shell Architecture

`WorkspaceShellModel` (observable, persisted in `UserDefaults`) gains:

- `openDocuments: [DesignDocumentKind]`, derived active document from `workspace`, and
  `openDocument`, `closeDocument`, `activateDocument` operations.
- `ribbonVisible` for collapsing the contextual ribbon.
- `expandedBrowserSections` for persistent design-browser disclosure state.
- Existing per-workspace `PanelLayout` (panel visibility/widths/tabs), toolbar section visibility,
  command palette and customizer flags stay and keep their persistence.

`AppWorkspace` adds `.library` and renames display titles: `Electronics Design`, `Schematic`,
`PCB Layout`, `3D PCB`, `Simulation`, `Library`. `primaryWorkspaces` drives the keyboard shortcuts ⌘1–⌘5, Workspace menu commands and palette
entries; document tabs remain the window's single workspace navigation path.

## 4. Design Browser

One expandable tree (`DesignBrowserView`) replaces the tabbed sidebar:

- **Project** — project name and folder; actions: Save, Reveal in Finder (when saved).
- **Schematics** — sheet hierarchy (nested child sheets) and components on the active sheet;
  context actions: Open, Rename Sheet…, Delete Sheet (non-root), Show in PCB, Edit Footprint….
- **PCB Layouts** — Board (opens PCB); nested Layers (visibility checkbox + active layer),
  Components (placed/unplaced; Place on Board, Zoom to, Show in Schematic, Edit Footprint…),
  Nets (select/probe, class badge).
- **Components** — all ECAD components with placed/unplaced badge; click cross-probes in the
  active schematic/PCB/3D view; actions: Show in Schematic, Show in PCB, Edit Properties…,
  Edit Footprint….
- **Libraries** — Built-in parts and Local library; click places/adds in the active editor;
  drag payloads unchanged; actions: New Component…, Import KiCad/SnapEDA…, Import Component
  Package…, Edit in Builder…, Export Package…, Show Library document.
- **Manufacturing** — export actions (Fabrication Files, BOM, USDZ, OBJ) and last export status.
- **Simulation** — shown only when the circuit can simulate; live state, Run/Pause/Stop/Reset,
  simulation log and serial monitor openers.
- **Firmware** — source files; click opens firmware/project workspace with the file selected;
  actions: Open, New Source File….

Each section is a disclosure row with a persistent expansion key. Real data only.

## 5. Contextual Ribbon

`ContextRibbon` renders grouped commands (`PSRibbonGroup`) per workspace. Quick-access
project/edit/simulation/view controls from the previous toolbar remain available in Row 2
(and stay governed by `ToolbarSection` customization).

- **Electronics Design**: Firmware (New File, Build & Run), Breadboard (Place, Check, Layout
  modes, Legacy PCB toggle), and Simulation (Run/Pause/Stop/Reset) only when the circuit can
  simulate. Workspace navigation stays in the document tabs.
- **Schematic**: Place (Component, Wire, Bus, Bus Entry, Junction, Net Label, Power, Ground,
  Sheet Port, Sheet, Text), Edit (Annotate, Undo/Redo), Inspect (ERC, Rename/Rules via ERC
  panel), View (fit/zoom/selection/grid/snap/markers), Transfer (Update PCB…, Open PCB,
  Detach).
- **PCB Layout**: Place (Component, Via, Route/Track, Autoroute), Draw (Copper Zone, Board
  Outline, Keepout, Dimension), Rules (DRC, Design Rules, Routing Settings, Track width),
  Edit (Unroute, Delete), View (fit/zoom/layers/ratsnest/grid), Transfer (Review Changes/Update
  from Schematic, Open 3D, Detach).
- **3D PCB**: Navigate (Orbit, Pan, Zoom In/Out/Fit), View (Section View toggle, zoom presets
  top/bottom/iso, orthographic, copper/silkscreen), Visibility (Components), Mechanical
  (Enclosure, Remove), Export (Fabrication, BOM, USDZ/OBJ).
- **Simulation**: Run (Run, Pause/Resume, Stop, Reset), Observe (Probe toggle, Waveforms,
  Simulation Log, Serial Monitor), Design (Open Schematic, Check).
- **Library**: Add (New Component, Import KiCad/SnapEDA, Import Package), Library actions.

## 6. Editing Patterns

- Click selects, Shift/⌘ toggles multi-selection, drag moves, double-click edits/opens sheet,
  right-click shows context menus, Escape cancels, Enter finishes polygons, Space+drag pans,
  middle-mouse pans, wheel pans/zooms, ⌘0 fits, zoom-to-selection available.
- Schematic adds: Junction tool (`.junction`), Ground tool (`.ground`, global `GND` port),
  Text note tool (`.text`, new `ECADTextNote` model object with selection/inspector/rendering),
  and Annotate (deterministic designator reassignment, undoable).
- PCB adds: Via tool (places a via on a copper trace), Keepout tool (new `ECADKeepout` model
  object rendered on canvas and enforced by DRC), Dimension tool (new `ECADDimension` rendered
  with measurement label), plus model validation for each.
- 3D adds camera interaction modes (orbit/pan), zoom commands, and section-view clipping.

## 7. Schematic → PCB Synchronization

New pure engine in `ECADCore/ECADSync.swift`:

- `ECADSyncBaseline` captures logical components (designator, value, footprint, pin mapping,
  sheet) and net membership at the last synchronization.
- `ECADSyncEngine.plan(snapshot:baseline:)` returns:
  - added, removed and modified components (with human-readable notes per change and a
    `footprintChanged` flag);
  - added, removed and changed nets with added/removed pins;
  - conflicts: footprint changes with existing routed copper, net changes affecting routed
    copper, and stale trace connections whose `connectedPins` no longer share the anchor net.
- `ECADSyncEngine.apply(...)` preserves all placements, traces, vias, and pours; detaches only
  stale logical `connectedPins` so the router/DRC see real airwires; returns the sanitized
  document, the new baseline, and the reviewed plan.
- `Workspace` owns the baseline (`syncBaseline`), resets it on new/open/import, exposes
  `syncPlan` and `applySyncToPCB()` (undoable store update), and keeps the last applied
  routing-review conflicts visible in the PCB workspace until the next sync.
- PCB workspace shows a pending-sync banner and ribbon badge; the Sync Review sheet lists every
  change grouped by Components and Nets, highlights conflicts, offers Show-in-Schematic /
  Show-in-PCB for items, and an explicit “Update PCB” action.
- Cross-probing continues through `ECADProjectStore.select` and existing probe listeners.

## 8. Simulation, Firmware, Library, Manufacturing

- Simulation ribbon exposes Run controls, a live Probe overlay in the simulation workspace
  (real `levels` data), a Waveforms bottom-panel tab plotting recorded level history
  (`waveformHistory`), simulation log, and serial monitor. All of these surfaces and actions
  are only available for circuits with at least one simulatable component and no unsupported
  components.
- Firmware files are reachable from the browser and open in the Electronics Design workspace
  code editor; existing compilation/flash flow is unchanged.
- Library document workspace provides the full-width library browsing/editing experience using
  the existing `ComponentLibrary`/`ComponentBuilder` infrastructure.
- Manufacturing stays driven by `ECADManufacturingExport` with the same files and warnings.

## 9. Source Changes

- `Sources/ECADCore/ECADModels.swift` — new annotation/board objects; document fields.
- `Sources/ECADCore/ECADProjectStore.swift` — validation for new object types.
- `Sources/ECADCore/ECADRouting.swift`, `ECADBoardChecks.swift` — keepout issue kind and DRC.
- `Sources/ECADCore/ECADSync.swift` — synchronization baseline, diff, apply.
- `Sources/CircuitMaker/WorkspaceState.swift` — workspace/document kinds, shell document tabs,
  ribbon/browser expansion persistence.
- `Sources/CircuitMaker/Workspace.swift` — sync baseline/lifecycle, waveform history, simulation
  probe, sheet rename, source-file selection, library document helpers.
- `Sources/CircuitMaker/AppShellView.swift` — new top chrome, document tabs, ribbon host,
  panels, status bar.
- `Sources/CircuitMaker/ContextRibbon.swift` — per-workspace contextual ribbon groups.
- `Sources/CircuitMaker/SidebarViews.swift` — replaced by `DesignBrowserView` tree.
- `Sources/CircuitMaker/LibraryWorkspaceView.swift` — library document workspace.
- `Sources/CircuitMaker/SyncReviewSheet.swift` — sync review UI.
- `Sources/CircuitMaker/ECADSchematicCanvas.swift`, `ECADActions.swift`,
  `ECADSchematicWindow.swift` — junction/ground/text tools, text rendering, inspector, annotate.
- `Sources/CircuitMaker/ECADPCBSession.swift`, `ECADPCBView.swift`, `ECADPCBWindow.swift` —
  via/keepout/dimension tools, selection, inspector, DRC shortcut.
- `Sources/CircuitMaker/ECADBoardPreview.swift` — 3D camera modes, zoom, section view.
- `Sources/CircuitMaker/DesignWorkspace.swift`, `BottomPanel.swift` — remove duplicated context
  bars in integrated workspaces, probe overlay, waveforms panel, new bottom tab.
- `Sources/CircuitMaker/CommandPalette.swift`, `CircuitMakerApp.swift` — new commands/menus.
- Tests — updated shell tests; new sync, keepout, shell document-tab and annotate tests.

## 10. Migration & Rollout

1. Model/engine additions with backwards-compatible decoding (new fields optional on read).
2. Shell models and document tabs (keep old ToolbarSection/SidebarTab persistence working).
3. Browser + ribbon + library workspace + simulation wave/probe.
4. Schematic and PCB new tools + 3D camera/section commands.
5. Sync review workflow wired into PCB workspace and menus.
6. Tests and verification: `CIRCUITMAKER_APPKIT_EDITOR=1 swift test`,
   `CIRCUITMAKER_APPKIT_EDITOR=1 swift build`, `node --test engine/bridge.test.cjs`.
