# PCB Studio 0.0.1.0

Use PowerShell 7 and the matching CLI on PATH. Set the paths and take revision and IDs from current results.

```powershell
pcb version --json
pcb schema --json
pcb doctor --json
pcb library --filter "Starter 0603" --json
pcb library --package "Starter:R_0603" --json
pcb inspect --board $board --json --non-interactive
pcb query --board $board --filter U1 --limit 20 --offset 0 --json
pcb query --board $board --type nets --json
pcb query --board $board --type pads --filter U1.1 --json
pcb query --board $board --type segments --limit 20 --json
pcb query --board $board --type vias --limit 20 --json
pcb query --board $board --type zones --limit 20 --json
pcb query --board $board --type mechanical --json
pcb query --board $board --type silk --json
pcb drc --board $board --engine internal --clearance 0.2mm --json
pcb drc --board $board --engine kicad --json
pcb plan --board $board --input $edits --output $plan --json
pcb diff --board $board --input $plan --json
pcb apply --board $board --input $plan --json
pcb history --board $board --json
pcb save --board $board --revision $revision --json
pcb export --board $board --revision $revision --format gerber,drill,step --output $newFolder --drc --json
```

Use `--library-dir` with library, plan or sync to select a .pretty directory or its parent. Search results include the seven bundled Starter footprints. See [placement](placement.md) for part operations.

## Create a project

```powershell
pcb new --directory . --name "Sensor Hub" --width 80mm --height 50mm --thickness 1.6mm --json
pcb inspect --board ".\Sensor Hub\Sensor Hub.kicad_pro" --json
```

The parent directory must exist. The CLI creates a new subdirectory and writes a matching KiCad 9 project and empty board immediately. Existing folders yield exit code 4. Use a Windows-compatible name and positive mm dimensions with up to six decimal places. The example shows the default dimensions. Use the returned `data.board` or `data.project` with `--board`. Both use the same board session. The project path requires a matching board filename. No schematic is created.

## Layer stack

Use `pcb new --layers 4` with the project arguments above. Valid counts are 2 (default), 4, 6 and 8. Read `data.stackup` from inspect for physical layer order and integer thicknesses in nm. Plan `setStackup` alone at the current revision.

```json
{"baseRevision":0,"operations":[{"op":"setStackup","count":4,"thickness":"1.6mm","gaps":["0.20mm","1.06mm","0.20mm"]}]}
```

The optional `foils` array gives one thickness per copper layer, starting at F.Cu. Each defaults to 0.035 mm. The optional `gaps` array gives one FR4 thickness per adjacent pair. Omit it to distribute the remaining thickness evenly. The sum must equal the board thickness. Review changes before applying. Move or remove objects on retiring layers first. Refill zones and check all layers with KiCad DRC. See `contracts/v1/stackup.schema.json`.

## Schematics and net classes

```powershell
pcb symbols --json
pcb symbols --input $symbolLibrary --json
pcb schematic --board $board --json
pcb erc --board $board --json
pcb sync --board $board --input $sheet --output $newPlan --json
```

Sync reads a KiCad 9 root schematic. Review additions, removals, new nets and pad assignments before applying the single plan. If `data.unchanged` is true, no plan is written. Use `--keep-extra` to retain unmatched board parts. Board-only parts are protected.

Parts match by reference and pins by number. Renumbering appears as removal and addition. Resolve value, package, pin or locked-removal conflicts first. New parts need a matching footprint library and receive provisional positions in the board layout. Only sheet paths needed for new parts are imported. Existing tracks, vias and zones keep their nets. Check placement, routing and DRC after applying.

Use `defineSymbol` in a separate plan with a unique id and a definition from `pcb symbols` under data.models. This imports a single unit's pin names and electrical types. Bind an existing part with `setSymbol` or pass model and sheet on `addFootprint`. Pin numbers must match. A blank model restores automatic selection.

Use `setSheet` with name and parent to create a child. Pass its existing UUID to rename or reparent it. The root ID is an empty string. Use `deleteSheet` on a single empty leaf. Moving a part between sheets preserves board coordinates and all net assignments. Net names are global.

```json
{"baseRevision":0,"operations":[
  {"op":"setSheet","id":"7d173132-1830-49fa-8d8d-a6c6980021e0","parent":"","name":"Power"},
  {"op":"setSymbol","id":"80c2b0ae-1b15-435f-a689-763dfc6e7c48","sheet":"7d173132-1830-49fa-8d8d-a6c6980021e0","model":"Resistor"}
]}
```

Substitute the current revision and actual part UUID. Use a separate plan for each class. Width and via sizes are new routing defaults. The internal checker uses the largest applicable clearance. Inspect data.design and data.netRules for current values. Use moveSymbol for independent sheet positions and setValue for a shared part value. See `contracts/v1/design.schema.json`.

```json
{"baseRevision":0,"operations":[{"op":"setNetClass","id":"Power","nets":["GND"],"width":"0.4mm","clearance":"0.25mm","size":"0.8mm","drill":"0.4mm"}]}
```

## Nets and pad assignments

Check `netEditingEnabled`. Query nets for codes, names and usage counts. Query pads for the exact reference, pad number, pad UUID, `netEditable` and current net. Filters match substrings. Confirm the exact target before editing. The following plan input targets the original Orbit sample.

```json
{"baseRevision":0,"operations":[
  {"op":"addNet","id":"5","name":"LED_CTRL"},
  {"op":"assignPadNet","id":"0297b4d7-5295-5995-843e-fc021970f29a","net":"5"}
]}
```

Keep manual net operations in a separate plan. Generated sync plans can combine part changes with `addNet` and `assignPadNet`. Omit the code on `addNet` for automatic numbering or provide an unused positive code when assigning pads in the same plan. Use `renameNet` with id and name to preserve the code. Use an empty net string on `assignPadNet` to detach a pad. Use `deleteNet` with id only after all references are removed. Code 0 is reserved. The internal schematic shares pad assignments. External files and KiCad rule settings stay untouched. Recheck routing, zone fills and DRC after changes. See `contracts/v1/nets.schema.json`.

## Inspection and verification

For the 3D view, inspect returns data.preview3D with thickness (nullable), board edges, copper arcs and an incomplete flag for unsupported outline objects. Each pad includes drillSize as a width and height pair or null. Distances are decimal strings in nm. These fields are read-only. The desktop infers package shapes and heights for visualization only. STEP exports still contain only the board.

KiCad mode requires kicad-cli 9. Read [verification](verification.md) for prerequisites and report comparison. Use a new output path. The plan file is the object under data.plan. Inspect it before applying. To undo or redo, run `pcb undo --board $board --transaction $target --revision $revision --json` or the corresponding redo command. Take the target from data.undo or data.redo of a fresh history result.

The envelope contains apiVersion, ok, revision, data, errors. Exit codes are 0 success, 1 internal, 2 arguments, 3 dependencies or I/O, 4 conflict, 5 validation, 124 timeout and 130 interrupted. Use --timeout 15s to adjust a request deadline. A timeout does not imply rollback.

## Silkscreen

Use `query --type silk` for board drawings and `query --type footprints` for reference labels. Check `editable` and the footprint's `movable` and `reference.visible` flags. The CLI supplies IDs for additions. Use the current revision.

```json
{
  "baseRevision": 0,
  "operations": [
    {"op":"addSilk","kind":"text","text":"REV A","layer":"B.SilkS","position":["12mm","6mm"],"height":"1.2mm","width":"0.18mm","angle":"90"},
    {"op":"addSilk","kind":"circle","layer":"F.SilkS","position":["8mm","6mm"],"end":["8.4mm","6mm"],"width":"0.1mm","filled":true}
  ]
}
```

Use `position` and `end` for a line, opposite rectangle corners or a circle's center and rim. For `poly`, give 3–1024 distinct `points` without repeating the first. Back text is mirrored automatically. Use `updateSilk` with an ID and changed fields, or `deleteSilk` with only the ID. To reposition a reference, use `moveReference` with a footprint ID and `local` in the footprint's current axes, for example `["0mm","-3mm"]`. Returned distances are integer nm strings.

## Outlines, cutouts and mounting holes

Check `mechanicalEnabled` and `mechanical` in `inspect`. Use the current revision. The following example assumes the original Orbit board. Pass the batch to plan, review the diff and apply the returned plan. Omit IDs on creation and on setOutline so the planner supplies a fresh UUID.

```json
{
  "baseRevision": 0,
  "operations": [
    {"op":"setOutline","points":[["-4mm","-3mm"],["76mm","-3mm"],["76mm","43mm"],["-4mm","43mm"],["-4mm","15mm"],["3mm","15mm"],["3mm","7mm"],["-4mm","7mm"]],"radii":["4mm","4mm","4mm","4mm","1mm","1mm","1mm","1mm"]},
    {"op":"addCutout","position":["59mm","5mm"],"size":["3mm","8mm"]},
    {"op":"addHole","position":["0mm","1mm"],"diameter":"3.2mm"}
  ]
}
```

Supply 3–256 vertices in contour order with implicit closure. Use a single `radius` or one entry per vertex in `radii`. A positive radius requires horizontal and vertical sides. Express a notch as extra contour vertices. For an internal rectangle, position is the top left. For a non-plated drill it is the center. Use `updateCutout` or `updateHole` with the object's UUID and changed fields, or `deleteCutout` or `deleteHole` with its UUID. Refill any pending zones and run KiCad DRC. Review Edge.Cuts and the NPTH drill file before fabrication.

## Copper zones

Check `zonesEnabled`, `zoneItems` and the net name in `inspect`. This example uses the Orbit sample at revision 0 with GND on net 1. Review the outline, layer and clearance before applying.

```json
{
  "baseRevision": 0,
  "operations": [{
    "op": "addZone", "net": "1", "layer": "F.Cu", "connection": "solid",
    "clearance": "0.2mm", "minThickness": "0.2mm", "priority": 0,
    "points": [["0mm","0mm"],["72mm","0mm"],["72mm","40mm"],["0mm","40mm"]]
  }]
}
```

Use `updateZone` with the UUID and changed fields, or `deleteZone` with the UUID alone. Use 3–1024 points in a single simple polygon. Apply through the usual plan and diff workflow. Changes to placement, routing or zones invalidate existing fills in the same transaction.

Desktop edits can trigger automatic refill. Refresh the revision after a desktop change. CLI edits require explicit refill.

Run `pcb refill --board $board --revision $revision --json` on the current revision before DRC or export when `zoneFillRequired` is true. This uses KiCad 9 pcbnew on a temporary copy and updates the session. Set `PCB_KICAD_PYTHON` to the interpreter's absolute path if needed. Check each zone for empty fills, run KiCad DRC and use the new revision for an explicit save.
