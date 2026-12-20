# PCB Studio 0.0.1.0

Use PowerShell 7 and the matching CLI on PATH. Set the paths and take revision and IDs from current results.

```powershell
pcb version --json
pcb schema --json
pcb doctor --json
pcb inspect --board $board --json --non-interactive
pcb query --board $board --filter U1 --limit 20 --offset 0 --json
pcb query --board $board --type segments --limit 20 --json
pcb query --board $board --type vias --limit 20 --json
pcb query --board $board --type zones --limit 20 --json
pcb drc --board $board --engine internal --clearance 0.2mm --json
pcb drc --board $board --engine kicad --json
pcb plan --board $board --input $edits --output $plan --json
pcb diff --board $board --input $plan --json
pcb apply --board $board --input $plan --json
pcb history --board $board --json
pcb save --board $board --revision $revision --json
pcb export --board $board --revision $revision --format gerber,drill,step --output $newFolder --drc --json
```

For the 3D view, inspect returns data.preview3D with thickness (nullable), board edges, copper arcs and an incomplete flag for unsupported outline objects. Each pad includes drillSize as a width and height pair or null. Distances are decimal strings in nm. These fields are read-only. The desktop infers package shapes and heights for visualization only. STEP exports still contain only the board.

KiCad mode requires kicad-cli 9. Read [verification](verification.md) for prerequisites and report comparison. Use a new output path. The plan file is the object under data.plan. Inspect it before applying. To undo or redo, run `pcb undo --board $board --transaction $target --revision $revision --json` or the corresponding redo command. Take the target from data.undo or data.redo of a fresh history result.

The envelope contains apiVersion, ok, revision, data, errors. Exit codes are 0 success, 1 internal, 2 arguments, 3 dependencies or I/O, 4 conflict, 5 validation, 124 timeout and 130 interrupted. Use --timeout 15s to adjust a request deadline. A timeout does not imply rollback.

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
