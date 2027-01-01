# Components, schematics and PCB design

## Component Builder

Use the **Libraries** section of the Design Browser, or the Library document
workspace, to create a component or import a KiCad symbol, footprint, or
SnapEDA ZIP. Select multiple KiCad files to pair a symbol with its footprint.

The builder previews schematic, generic breadboard, and PCB views. Edit pin
numbers, names, coordinates, electrical types, and symbol graphics before
publishing. Record the source, author, and license from the export in Details.

The Behavior tab provides JavaScript templates for pin, I²C, and SPI events.
The onEvent(state, event, context) function can drive a pin with
context.drive(pin, volts), release it with highZ, read it with readVoltage,
and schedule events with after(ms, token). I²C and SPI templates bind bus pins
during the init event. Scripts execute in a separate simulation process with
no native file or network APIs exposed.

SPICE models use a single .subckt with explicit terminal-to-pin mapping.
Select an ngspice executable in Settings to enable DC operating points.
Models are restricted to device statements and selected directives.
Coupling is approximate and updated at the simulation frame rate.

Published versions are immutable. Export or import a .circuitmakercomponent
package from the local library. Projects store the package ID, version,
and content hash and request missing packages when opened.

## Schematics

Open the **Schematic** workspace from the workspace switcher (⌘2). The ribbon
places components, wires, buses and bus entries, junctions, net labels, power
and ground symbols, sheet ports, sheets and text notes. Right-click a pin to
name its net; matching labels connect electrically in both the simulator and
PCB editor. Double-click a sheet symbol to enter it except the root sheet.
**Annotate** assigns designators deterministically as one undoable edit. Use
**ERC** to run schematic checks, and edit a selected component's designator and
properties in the inspector.

## PCB workflow

1. Switch to the **PCB Layout** workspace (⌘3). Schematic components appear
   under Unplaced in the Design Browser and ribbon. Click one to place it, then
   drag or rotate it.
2. Select a footprint and choose Edit Pads or Edit Footprint to adjust
   dimensions or load a KiCad footprint. Generic footprints must be checked
   against the datasheet.
   The Uno R3 uses the KiCad module outline, header locations, and mounting-hole
   locations. Older projects can use **Use Uno R3 Module** in the inspector.
   Check existing routes afterward.
3. Fabrication outlines are visible by default. Use Footprint Layers to show
   courtyards or toggle pin names. Imported KiCad graphics and mounting holes
   are retained when present. Edit Pads includes an outline editor.
   Uno mounting holes are visual by default. Enable **Drill carrier board**
   in the hole settings if the carrier should have matching holes.
4. Select Route, click a pad, and click corners or another pad on the same net.
   Tracks can branch from existing copper. Choose the copper layer and use
   Via to change layers while routing. **Via** places a via on existing copper,
   **Keepout** draws a keepout polygon on the active copper layer (enforced by
   DRC), and **Dimension** places a measured dimension label.
5. Run **DRC** to review unrouted nets, copper clearances, outline clearance,
   drill checks and keepouts. The Sync banner above the canvas reports pending
   schematic edits; **Review** lists changed components and nets, and **Update
   PCB** applies them while keeping placement and routing (see below). Export
   writes Gerbers, plated drill, reference legend, BOM, and placement CSV to a
   new folder.
6. Use the **3D PCB** workspace (⌘4) to orbit, pan and zoom the board, clip a
   section view, toggle copper/components/silkscreen, load an enclosure model
   and export fabrication, BOM, USDZ or OBJ.

**Schematic → PCB synchronization.** Logical edits in the schematic
(components, values, footprints, pin mappings, sheets and nets) are compared
with the last synchronized baseline. The PCB workspace shows a pending-sync
banner and badge, and **Review Schematic → PCB Changes** (⇧⌘U) groups added,
removed and modified components and nets and highlights conflicts:
footprint changes affecting routed copper, net changes on routed copper, and
stale trace connections. **Update PCB from Schematic** preserves placement,
traces, vias and pours and detaches only stale logical `connectedPins` so
airwires and DRC stay accurate; conflicts from the last update remain visible
in the PCB workspace until the next sync.

The legacy PCB canvas supports rectangular two-layer boards. The ECAD PCB
Layout window supports two- and four-layer stacks and copper pours with a
conservative raster preview. Neither editor includes differential-pair
routing, length tuning, solder paste, plated slots, silkscreen or soldermask
DRC, impedance rules, or a full fabrication rule deck. The ECAD autorouter is
grid-based: it routes one airwire at a time without rip-up or rerouting,
ignores pour copper, and uses through vias spanning every copper layer.
Imported footprints require verification, especially unsupported pad shapes
and mechanical holes. Inspect fabrication output in an independent Gerber
viewer before ordering.

## ECAD schematic and PCB editors

Schematic, PCB Layout, 3D PCB and Simulation are workspaces in the main window
backed by `.circuitmaker/ecad.json`. Schematic and PCB can optionally be
detached into dedicated windows from the ribbon or Workspace menu. All views
share the ECAD document, selection and cross-probing.

- **Schematic annotations.** The Schematic ribbon adds Junction, Ground (`GND`
  global port), Text notes and Annotate. Text notes are stored in `textNotes`;
  PCB keepouts (`keepouts`) are drawn on the active copper layer and enforced
  by DRC; dimensions (`dimensions`) show a measurement label. All new objects
  validate in the resolver and older documents decode with empty defaults.
- **Schematic → PCB synchronization.** Pending logical changes appear in a
  banner above the PCB canvas and as a ribbon badge. The review sheet lists
  added, removed and modified components and nets with per-item actions to
  show items in either editor and highlights conflicts. Applying the update
  preserves placement and routed copper and adds an undoable edit only when the
  document changes.
- **Rules** opens the design rules sheet. Edit board defaults (clearance,
  trace width, via diameter and drill, two- or four-layer stack), manufacturing
  checks (hole-to-hole spacing, minimum annular ring and courtyard clearance)
  and named net classes with patterns such as `+5V`, `GND` or `SIG_*`,
  clearance, trace width, optional minimum trace width, via dimensions and
  priority. Matching ignores case and supports `*` and `?`; the
  highest-priority matching class wins and ties go to the earlier class. The
  sheet previews which nets each class matches. Saving is validated as one
  undo step.
- **Rule-aware routing and DRC.** Starting a route on a pad loads that net's
  trace width and via size into Routing Settings; the popover shows the
  active class rule. Clearance between two nets is the larger of their two
  rules. DRC checks copper clearance, board edges, minimum trace width for
  classes that set one, annular rings on plated pads and vias (including drills
  larger than the pad), hole spacing across plated pad drills, vias and
  board-drilled mechanical holes, courtyard overlap or clearance between placed
  footprints (honoring rotation and bottom-side mirroring), and unrouted
  connections. Interactive via placement also rejects vias closer than the hole
  spacing, and the autorouter keeps its through vias clear of existing drills.
  Pour fills and their clearance use the same rules; picking a pour net loads
  its clearance.
- **DRC panel.** The panel under the PCB canvas shows error and warning counts,
  lets you filter by category (clearance, board edge, trace width, annular
  ring, hole spacing, courtyard, keepout, unrouted, footprint review or model),
  and displays layer and position details for each issue. Clicking an issue selects
  its copper layer and focuses the canvas; the copy button places the plain-text
  `ECADBoardChecks.report` output on the pasteboard. Red markers are errors and
  orange markers are warnings.
- **NETS** lists every resolved net with a class badge. Click a net to
  highlight its pads, traces, vias and rat's-nest lines and show its rule in
  the status bar; click again to clear. Selecting a pin, trace, via or pour
  shows its net, dimensions and resolved rule in the Selection panel.
- **Autoroute** runs the grid router asynchronously with a spinner in the
  status bar. It routes the remaining airwires on the current placement and
  stack, using net class widths, clearances and vias, avoids foreign copper
  and the board edge, and adds the result as one undo step. The status bar
  reports routed, already-connected and failed connections plus added traces,
  vias and length; failed airwires remain visible in the rat's nest and DRC.
  **Unroute** removes all traces and vias in one undo step while keeping
  placements and pours.
- **Placement.** Selecting a placed component shows numeric X/Y and rotation
  fields, a bottom-side toggle and Apply, plus Rotate 90°, Flip side and
  Unplace. Dragging on the canvas still works; moving or rotating clears
  affected `connectedPins` metadata so airwires are recomputed.
- Undo and Redo cover rules, placement, routing, autorouting, unroute and
  pour edits. After autorouting or changing rules, review the DRC panel and
  refresh pours before export.
