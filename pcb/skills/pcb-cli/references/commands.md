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
