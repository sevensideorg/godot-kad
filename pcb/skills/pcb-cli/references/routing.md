# Manual routing

Reuse an observed revision; use status for routingEnabled and the layer stack. Query the needed nets, pads and copper, and request inspect for net rules or geometry not already available. Confirm the active layer and intended net by name. Coordinates are decimal strings in nm; pad local coordinates need the footprint pose. Use current nonzero net IDs. Refresh affected state after a revision conflict.

| Operation | Fields |
| --- | --- |
| addTrack | net, layer (enabled copper layer from data.stackup.layers), start, end, width |
| addVia | net, position, size (outer diameter), drill |
| updateTrack or updateVia | id and changed fields from the corresponding add operation |
| deleteTrack or deleteVia | id only |

Use two-element arrays for start, end and position. Each length must be a string with mm or nm, resolved to whole nanometres. Width and drill must be positive, size greater than drill. Use distinct existing lowercase UUIDs with editable=true for edits. Omit id on additions so plan assigns fresh UUIDs. Reuse the resulting plan on retry.

Each straight segment is one operation. Place consecutive endpoints at the exact same coordinates. A through via spans every copper layer. Include matching updateTrack operations to move coincident ends with a via. Deleting a via leaves adjacent tracks in place. The CLI accepts up to 1,000 distinct targets including placement changes in one transaction. Check beforeCopper and afterCopper in the diff.

On a fresh copy of Orbit, this example creates a reviewable plan for a test path with open ends.

```powershell
./skills/pcb-cli/templates/plan-route.ps1 -Board $board -NetName '+3V3' -Start 6mm,7mm -Via 12mm,7mm -End 15mm,10mm -Plan $plan
```

Only simple 2/4/6/8-layer boards without unsupported zones, groups or copper arcs support these edits. The core rejects duplicate geometry and checks edited copper for direct contact with other nets on intersecting layers using simplified pad shapes. Placement changes leave tracks fixed. Check connectivity, clearances, holes, board edges and actual pad geometry in KiCad after saving. Run [DRC](verification.md) after applying. After edits, check zoneFillRequired and [refill zones](../../pcb-route/references/copper.md#copper-zones). Tracks do not reconnect automatically.
