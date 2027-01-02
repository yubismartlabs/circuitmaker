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
│ [traffic lights]  New/Open/Save │ Document tabs: Project • Schematic • PCB… +│  Row 1 (38 pt)
│                        Commands ⌘K   Panels ▾   Ribbon collapse              │
├──────────────────────────────────────────────────────────────────────────────┤
│ Contextual ribbon: grouped commands for the active workspace                 │  Row 2 (48 pt, collapsible)
├──────────────┬───────────────────────────────────────────────┬───────────────┤
│ Browser      │                                               │ Inspector     │
│ (hierarchical│              Canvas / Workspace               │ (selection,   │
│  design tree)│                                               │  rules, sync) │
│              ├───────────────────────────────────────────────┤               │
│              │ Output panel (Console, ERC, DRC, Sim, Serial, │               │
│              │ Waveforms, Manufacturing, Build)              │               │
├──────────────┴───────────────────────────────────────────────┴───────────────┤
│ Status bar: workspace · project · save state · tool hint/status · counts · sim│
└──────────────────────────────────────────────────────────────────────────────┘
```

There is no secondary quick-toolbar row. Project controls and global utilities share the title
row with the document tabs, and workspace commands live in the one contextual ribbon.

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
- `expandedBrowserSections` for persistent design-browser disclosure state. `Project` and
  `Schematics` start expanded; every other section starts collapsed.
- Existing per-workspace `PanelLayout` (panel visibility/widths/tabs), toolbar section visibility,
  command palette and customizer flags stay and keep their persistence. The Library workspace
  defaults to browser, inspector and output panels hidden so its own list/detail panes use the
  full window. The output panel starts at 160 pt and can be collapsed from its own tab bar.
- One shared status bar in `AppShellView` folds workspace identity, save state, contextual tool
  hints, editor status, live counts and simulation state together. Integrated workspaces no
  longer render duplicate local status strips; detached Schematic/PCB windows keep their local
  context/status bars.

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
  drag payloads unchanged; context actions: Edit in Builder…, Export Package…, Open Library
  Document. New Component and Import live in the Library ribbon Add group (and Circuit menu /
  Command Palette) rather than duplicating buttons in the browser section.
- **Manufacturing** — export actions (Fabrication Files, BOM, USDZ, OBJ) and last export status.
- **Simulation** — shown only when the circuit can simulate; live state, Run/Pause/Stop/Reset,
  simulation log and serial monitor openers.
- **Firmware** — source files; click opens firmware/project workspace with the file selected;
  actions: Open, New Source File….

Each section is a disclosure row with a persistent expansion key (Project and Schematics
expanded by default, everything else collapsed). Real data only.

## 5. Contextual Ribbon

`ContextRibbon` renders grouped commands (`PSRibbonGroup`) per workspace. There is no second
quick-toolbar row; title bar project controls and ribbon groups stay governed by
`ToolbarSection` customization, while panels/Command Palette live in the title bar utilities.

- **Electronics Design**: Firmware (New File), Circuit (Place, Check, Layout menu, Schematic
  toggle, Tools menu with Component Builder and Legacy PCB editor), Edit (Undo/Redo), and
  Simulation (Run/Pause/Stop/Reset) only when the circuit can simulate. Workspace navigation
  stays in the document tabs.
- **Schematic**: Place (Component menu with Import Current Circuit, Select, Wire, Label, More
  tools), Inspect (ERC, Markers), Transfer (Review, Update PCB, Open PCB), Edit (Annotate,
  Undo/Redo), View (Fit, Selection, View menu with zoom/grid/snap), Window (Detach/Attach).
- **PCB Layout**: Place (Component menu for unplaced schematic parts), Route (Select, Route, Via, Autoroute, Draw menu), Check (DRC, Rules, Routing
  settings, Track width), Transfer (Review, Update PCB, 3D PCB), Edit (Unroute, Delete,
  Undo/Redo), View (Fit, Selection, active layer, Display menu), Window (Detach/Attach).
- **3D PCB**: Navigate (Orbit, Pan, Fit, View menu with presets, projection and section view),
  Show (Copper, Components, Silkscreen), Mechanical (Enclosure), Export (Fabrication, BOM,
  3D Model USDZ/OBJ).
- **Simulation**: Run (Run, Pause/Resume, Stop, Reset), Observe (Probe toggle, Waveforms,
  Simulation Log, Serial Monitor). Navigation and ERC live in their own workspaces.
- **Library**: Add (New Component, Import KiCad/SnapEDA / Component Package). No workspace
  navigation group; document tabs remain the single navigation path.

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
  the existing `ComponentLibrary`/`ComponentBuilder` infrastructure. Its list/detail panes fill
  the window because browser, inspector and output panels start hidden for that workspace; the
  panels remain one menu toggle away and layouts persist per workspace. The first part is
  selected on open so its details are immediately visible, and the selection follows filtering.
- Empty Design, Schematic, PCB and 3D PCB workspaces show a centered start prompt with real
  actions (place a part/component, open Library/Schematic, place unplaced components on the
  board). Prompts vanish as soon as the workspace has content, keeping blank projects calm
  without leaving the user at an unexplained canvas.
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
