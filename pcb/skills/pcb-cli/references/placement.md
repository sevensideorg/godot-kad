# Placement

Use query with a reference filter, then match exact reference and UUID. Keep the original board origin. Positive X points right and positive Y down. Returned coordinates are integer nanometres encoded as decimal strings. Angles are decimal degree strings normalized to [0, 360). Positive rotation is counterclockwise.

## Add, duplicate and delete

Check `partsEnabled` on inspect. Find a package with `pcb library --filter 0603 --json`. Preview the exact name with `pcb library --package Starter:R_0603 --json`. The following example uses a fresh board at revision 0.

```json
{"baseRevision":0,"operations":[{"op":"addFootprint","package":"Starter:R_0603","ref":"R40","value":"47k","position":["10mm","5mm"]}]}
```

The CLI stores the selected KiCad 9 module in the plan. Review the module before applying. For `duplicateFootprint`, replace package with `source` set to the original footprint UUID. Omit value to retain the original. Both operations generate fresh IDs and require an unused reference. Copies retain side and angle, start unlocked and have no net or schematic assignments. For `deleteFootprint`, supply only op and id. Deleting a part leaves all copper tracks and vias in place. Check connectivity and clearance afterwards. See `contracts/v1/parts.schema.json`.

## Placement

Use the current boardId, baseRevision and an operations array. Use 1–1000 distinct target IDs. Single-part commands include op and id. Group commands use op and ids. Check the matching contracts/v1/placement.schema.json in the package.

| op | Additional fields | Effect |
| --- | --- | --- |
| move | x and y, or dx and dy | Absolute coordinates or relative offsets with mm or nm units |
| rotate | angle | Absolute angle about the part origin, up to six fractional digits |
| rotate | degrees, optional pivotId | Relative rotation. A shared pivot requires a multiple of 90° |
| flip | optional pivotId | Reflect across the vertical line at the pivot, exchange F/B layers and adjust pad geometry |
| lock, unlock | none | Set the placement lock. Obtain explicit authorization before unlocking |
| translate | ids and dx, dy or ids, pivotId and x, y | Shift all selected origins by the same distance or place the pivot at an absolute position |
| align | ids, axis, pivotId, optional edge | Align to the pivot along x or y. Use origin (default), min (left/top) or max (right/bottom) |
| distribute | ids and axis | Space three or more origins equally, keeping both endpoints fixed |
| distribute | ids, axis, pitch and pivotId | Space two or more origins at a positive fixed distance, e.g. 2.54mm |

For group commands supply unique UUIDs in ids. The pivot must belong to the group. Even fixed targets must be movable. Use x or y for axis. Distribution follows increasing coordinate order, preserving ID list order for ties. Reject a plan if it changes more parts than authorized.

Edge alignment uses conservative bounds of transformed shared pad profiles. Check data.warnings for padBoundsOverlap pairs (up to 100) involving changed parts. The check compares supported footprints on the same side and can include existing overlaps. Rounded pads use rectangular bounds. The check excludes component bodies, board edges, clearance rules and opposite-side interference. Run full DRC separately.

For rotate and flip, omitting pivotId keeps each part at its own origin. For a group rotation or flip, repeat the same pivotId in every operation including the pivot itself. Positions are evaluated against the same base revision. An invalid target rejects the whole batch. Unchanged parts are omitted from the diff. An entirely unchanged plan is rejected.

Check `capabilities.move`, `.rotate` and `.flip` (`supported`, `available`, `reason`); `editable` describes shape editing and does not prevent rigid placement. Compatibility flags are `movable`, `rotatable`, `flippable` and `lockable`. A custom pad can remain shape-read-only while its footprint moves. Inspect `geometryIssues` and internal DRC coverage; use KiCad for project DRC. Known `groups` containing only footprints accept move/rotate/flip/lock/unlock by group UUID; the core expands all members atomically. Absolute group moves place the first member in the returned members list. Partial, mixed, unknown and locked groups are rejected. Review beforePose and afterPose for every changed part. Check boundaries, design rules and clearance separately. Fixed tracks can become disconnected. Do not infer an electrical connection from overlap.

[plan-placement.ps1](../templates/plan-placement.ps1) prepares a reviewable multi-part plan and stops after diff. [move-one.ps1](../templates/move-one.ps1) prepares a +1 mm X translation and accepts -Apply when authorized. Saving is separate.

Placement plans default to `placementRouting:"fixed"`. Read `data.connections` for lost/gained/retained endpoint contacts, affected nets, net-island counts and refill state. Check both endpoint and net-analysis completeness. Choose `placementRouting:"repair"` with optional `repairClearance:"0.2mm"` to add local reconnects without changing existing copper. Failed repair changes nothing. Review the added tracks, then refill and check the same revision. See [shared geometry and connectivity](../../../docs/geometry.md) for scope and limits.
