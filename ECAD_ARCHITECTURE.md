# ECAD architecture

CircuitMaker remains a macOS 14 Swift package. The existing workspace, simulator, PCB editor and project format remain available.

## Modules

- `Sources/ECADCore/ECADModels.swift` contains versioned, Codable document types for symbols, physical footprints, 3D asset references, supplier snapshots, sheet hierarchy, connectivity, placement and routing.
- `Sources/ECADCore/ECADProjectStore.swift` contains validation, hierarchical net resolution, airwire generation, undo and redo, and the main-actor observable store.
- `Sources/ECADCore/ECADRouting.swift`, `ECADBoardChecks.swift`, `ECADBoardGeometry.swift` and `ECADAutorouter.swift` own interactive routing, DRC/pour fills, copper geometry/connectivity and the grid autorouter.
- `Sources/CircuitMaker/ECADComponentAdapter.swift` converts imported KiCad/SnapEDA definitions into independent ECAD instances. The current component library and circuit document are unchanged.
- `Sources/CircuitMaker/ECADDesignRulesEditor.swift` edits board defaults and net classes; `ECADBoardPreview.swift` and `ECADBoardScene.swift` provide the 3D/manufacturing window.
- `Sources/ECADManufacturing` serializes Gerber, drill, BOM and placement output. `Tests/ECADCoreTests` covers the core model, rules, routing, autorouter, annotations and sync; `Tests/CircuitMakerTests` covers the adapter, canvas geometry, PCB session, shell workflow models and sync lifecycle.

The schematic, PCB, 3D and library workspaces live in `Sources/CircuitMaker`, alongside the shell (`AppShellView`, `ContextRibbon`, `SidebarViews`, `SyncReviewSheet`). PCB geometry, routing, clearance checks, net rules, the autorouter and pour previews live in `Sources/ECADCore`; `ECADSync.swift` implements the schematic → PCB baseline, diff and apply engine.

## Connectivity

Each component belongs to a sheet. Wires connect endpoints on the same sheet. A sheet entry on the parent links to a port on the child. Same-name sheet ports and labels connect within their sheet. Global power ports with the same name connect across sheets. Explicit junctions connect wires that meet there.

The resolver validates references and hierarchy before accepting an edit. It derives nets and airwires from the document. A missing placement represents an unplaced footprint. A trace can identify its connected pins to remove the corresponding airwires. Traces that no longer match their logical net produce warnings.

## Cross-probing

Call `store.select(.component(id), from: .schematic)` or select a net or pin from any view. The observable probe exposes affected components and pins, the sheet when unambiguous, and a PCB focus point when placements exist. Views can use this state to highlight and center their content.

## Boundaries

Supplier information is stored as a timestamped snapshot. Live distributor requests and credential management are future work. The 3D asset reference records file paths and transforms; rendering and STEP conversion are future work. The adapter supports common KiCad pad shapes and vector graphics and rejects unsupported pad shapes. The ECAD document is saved alongside the existing project in `.circuitmaker/ecad.json`.

## Phase 2 schematic editor

Open the **Schematic** workspace (⌘2), or detach it into its own window. It
uses a native AppKit view for vector drawing, pointer input, scrolling and
magnification. The editor supports grid selection, component placement,
orthogonal wires, junctions, labels, sheet symbols, sheet ports, global power
ports and bus entries.

- Drag components, ports, junctions and sheet symbols to move them. Attached
  wires retain orthogonal routes.
- Use the Wire tool to click a pin or wire, add corners and finish on another
  endpoint. Double-click empty space to end at a junction.
- Double-click a sheet symbol to enter it. Place a Port inside a child sheet
  to create its corresponding entry on the parent.
- Draw a Bus, then use Bus Entry to connect individual named signals. Names
  such as SPI[0..3] provide signal suggestions. Named harness entries can
  use arbitrary signal names.
- Space-drag, middle-drag or Option-drag pans. Pinch or Command-scroll zooms.
  R rotates a selected component, Delete removes the selection, and Command-Z
  undoes edits.
- The ribbon adds Junction, Ground (global `GND` port), Text note and Annotate
  tools. Text notes are selectable and editable in the inspector; Annotate
  reassigns designators deterministically as one undoable edit.
- Electrical rules flag floating inputs, duplicate designators, multiple
  outputs and wired no-connect pins. Click an issue to focus its pin.

The schematic is saved in .circuitmaker/ecad.json alongside the existing
sketch metadata. Opening an older project initializes it from the circuit
connectivity. Place > Import Current Circuit replaces the ECAD schematic
with the current circuit after confirmation. Subsequent edits in the ECAD
windows and the simulator's circuit canvas are independent. The 60/120 fps
target has not been benchmarked.

## Phase 3 PCB layout

Open the **PCB Layout** workspace (⌘3), or detach it into its own window. The
schematic and PCB editors share the ECAD document and selection. New schematic
parts appear in the unplaced list and the ribbon. Place or select a footprint
to inspect its pads, courtyard, silkscreen and fabrication artwork. The footprint editor supports pad mapping
and explicit verification of generic footprints. Import Current Circuit also
converts existing legacy PCB placements, traces and vias where references match.

Use the layer panel to select copper and toggle visibility. Route from a pad
or existing copper, click to commit segments, and press V to place a via and
switch layers. Tab opens routing settings, Space changes the corner style,
and Shift-S toggles single-layer mode. Select and drag components to place
them. R rotates, F flips, Delete removes selected routing or unplaces a part,
and Command-Z undoes edits. Right-click for contextual actions. Board outline
and copper pour tools accept vertices and finish on double-click or Return.

Walkaround uses a bounded visibility search. Shove moves eligible straight
traces while preserving endpoints and rejecting unsafe moves. Hug-and-push
chooses between those strategies. Complex routing can still require manual
editing. DRC checks copper clearance, board edges, vias and unrouted links.
Pour previews use conservative raster cells and approximate thermal relief.
These previews are not suitable for fabrication output. 3D preview and
manufacturing export are covered in Phase 4.

## Phase 4 3D preview and manufacturing export

Open **3D Board & Manufacturing** from the PCB toolbar's 3D button. The window
renders the board and component bodies in an orbiting SceneKit scene and
exports fabrication data. Exports write Gerber copper, silkscreen, soldermask
and outline files, Excellon drill data, a BOM CSV and a placement CSV into a
new folder, validating board geometry first. Preview pours remain raster
approximations; inspect fabrication output in an independent Gerber viewer
before ordering.

## Phase 5 net classes and rule-aware design engine

`ECADBoard.netClasses` holds named `ECADNetClass` rule sets. Each class has one
or more glob patterns (`*`, `?`, case-insensitive) and concrete values for
clearance, trace width, optional minimum trace width, via diameter/drill and a
priority. A net resolves to the highest-priority matching class; ties go to
the class defined first. Unmatched nets use the board defaults
(`ECADRules.defaultRule`). `ECADSnapshot.netRules` caches the resolved rule of
every net after validation; boards saved before net classes existed still load
with an empty class list.

Every consumer resolves rules the same way:

- `ECADRules.clearance(between:and:board:)` returns the larger of the two
  nets' clearances and is used by the interactive router, via checks, pour
  fills, DRC clearance checks and the autorouter.
- Board-edge clearance uses the copper object's own net rule.
- DRC enforces each net's optional `minTraceWidth` on traces and names the
  class in the issue; DRC also reports required clearances.
- `ECADRouter.plan` and `ECADRouter.viaIsClear` query with the board's widest
  clearance and compare against the two-net effective clearance, so classes
  with clearances smaller or larger than the board default both behave
  correctly.
- Starting a route on a pad loads the net's `traceWidth` and via pair into the
  routing settings. Picking a pour net loads the net's clearance.

The PCB **Rules** button opens a sheet editing board defaults (clearance,
trace width, via dimensions and a two- or four-layer stack) and net classes.
The sheet previews which project nets each class matches and validates names,
IDs, patterns, dimensions and via ratios through the resolver before saving.
Saving is a single undoable edit.

## Phase 6 grid autorouter and PCB inspection UI

`ECADAutorouter.route(_:options:)` runs a conservative grid maze router in
`Sources/ECADCore/ECADAutorouter.swift`. For each remaining airwire, shortest
first, it rasterizes foreign copper with the effective two-net clearance and
the board edge with the net's edge clearance, then searches every copper layer
with an eight-direction A* search (no diagonal corner cutting, octile
heuristic). Layer changes use through vias spanning every copper layer with
the net's via dimensions and a configurable via cost. Pad centers connect to
free nearby grid cells through clearance-checked connectors. Existing copper
is never moved or removed; connections already joined by copper are skipped.
Routes are returned as a new document plus counts and per-airwire failures.

The default grid is derived from the board size (at least 0.15 mm, coarsened
to keep the grid under 500,000 cells); options accept a cell size, a net
filter and a via cost. The router ignores copper pours as obstacles because
pour fills re-flow around new traces; refresh the pour preview after
autorouting. Failed airwires remain rat's-nest lines and DRC issues, with the
first failure reason shown in the status bar. The PCB toolbar runs autoroute
asynchronously with a progress spinner and applies the whole result as one
undo step; **Unroute** removes all traces and vias in one undo step while
keeping pours and placements.

The PCB side panel adds a **NETS** list with resolved class badges. Clicking a
net highlights its pads, copper and rat's-nest lines and shows resolved rule
details; selecting a pin, trace, via or pour shows its net, layer or
dimensions and resolved rule. Selecting a placed component exposes numeric X/Y
and rotation fields, a bottom-side toggle and Apply alongside Rotate, Flip and
Unplace. Placement edits clear affected `connectedPins` metadata so the
resolver recomputes airwires. The routing settings popover and status bar show
the active rule and autoroute progress.

## Phase 7 manufacturing design checks

`ECADBoard` adds three backward-compatible design-check values with defaults:
`holeClearance` (0.25 mm), `minAnnularRing` (0.15 mm) and
`courtyardClearance` (0 mm). Legacy documents decode the defaults; the resolver
rejects non-finite or negative values. The Rules sheet edits them under
**Manufacturing checks** and the PCB side panel summarizes them.

`ECADBoardChecks.check(_:)` tags every issue with an `ECADBoardIssueKind`
(`clearance`, `edge`, `width`, `annularRing`, `holeSpacing`, `courtyard`,
`keepout`, `unrouted`, `footprintReview`, `model` or `other`) and a corresponding
`error`/`warning` severity. New checks:

- **Courtyards**: world-space courtyard rectangles honor rotation and
  bottom-side mirroring. `ECADGeometry.convexGap` reports penetration depth for
  overlaps and the true edge-to-edge distance for disjoint rectangles against
  `courtyardClearance`; zero flags overlap only.
- **Hole spacing**: `ECADDrills.all(in:)` collects placed plated pad drills,
  board-drilled mechanical holes (`drillOnBoard`) and via drills. Every pair
  must keep at least `holeClearance` edge-to-edge regardless of net; overlapping
  holes are reported even with zero clearance.
- **Annular ring**: plated pads use `(min(width, height) - drill) / 2`; vias use
  `(diameter - drill) / 2`. Rings below `minAnnularRing` are errors, including
  drills larger than the pad.

Interactive via placement (`ECADRouter.viaIsClear`) also enforces hole spacing
against existing drills. The autorouter blocks via cells within hole clearance
of existing drills and rejects net classes whose via annular ring is below the
board minimum instead of producing guaranteed violations.

The PCB DRC panel shows error and warning counts, a category filter with
per-kind counts, kind icons and markers (red errors, orange warnings), issue
layer and position details, and a Copy button that writes the plain-text
`ECADBoardChecks.report(_:)` report. Clicking an issue still switches to its
copper layer and focuses the canvas.

## Phase 8 workspace shell and schematic → PCB sync

`WorkspaceShellModel` in `WorkspaceState.swift` persists open document tabs,
the active workspace, ribbon visibility and browser disclosure state alongside
per-workspace layouts, panels and toolbar sections. `AppShellView` hosts the
project/document-tab row, workspace switcher, contextual ribbon, browser,
inspector, output panel and status bar; `ContextRibbon` supplies the command
groups for each workspace. The Design Browser and Library window workspace use
the existing `ECADProjectStore`, component library and builder.

`ECADSync.swift` defines `ECADSyncBaseline`, `ECADSyncPlan`, `ECADSyncConflict`
and `ECADSyncEngine.baseline/plan/apply`. Baselines capture logical component
and net state; plans diff them into added/removed/modified components and nets
plus conflicts; apply returns the sanitized document with stale logical
`connectedPins` detached while preserving placement, traces, vias and pours.
`Workspace` resets the baseline on new, open and import, exposes `syncPlan`,
and applies updates as one store edit only when the document changes. The PCB
workspace shows pending and post-update conflict banners, and the review sheet
supports cross-probing every item.

New validated document fields — `textNotes` (`ECADTextNote`), `keepouts`
(`ECADKeepout`) and `dimensions` (`ECADDimension`) — decode to empty arrays for
older projects. Keepouts must use a copper layer and a valid polygon; the
resolver rejects blank or overlong text notes, out-of-sheet notes and zero
length or non-finite dimensions. `ECADBoardChecks` reports `keepout` errors
when copper on the keepout's layer intersects its polygon.
