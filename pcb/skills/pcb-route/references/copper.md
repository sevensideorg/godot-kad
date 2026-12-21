## Layer stack

Use `pcb new --layers 4` when creating a new board. Valid counts are 2 (default), 4, 6 and 8. Read `data.stackup` from inspect for physical layer order and integer thicknesses in nm. Plan `setStackup` alone at the current revision.

```json
{"baseRevision":0,"operations":[{"op":"setStackup","count":4,"thickness":"1.6mm","gaps":["0.20mm","1.06mm","0.20mm"]}]}
```

The optional `foils` array gives one thickness per copper layer, starting at F.Cu. Each defaults to 0.035 mm. The optional `gaps` array gives one FR4 thickness per adjacent pair. Omit it to distribute the remaining thickness evenly. The sum must equal the board thickness. Review changes before applying. Move or remove objects on retiring layers first. Refill zones and check all layers with KiCad DRC. See `contracts/v1/stackup.schema.json`.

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
