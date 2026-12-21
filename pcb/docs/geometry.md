# Footprint geometry and placement

`pcb schema --json` advertises geometry version 1. `inspect` and `query` retain existing footprint and pad fields and add:

| Field | Meaning |
| --- | --- |
| `geometryProfiles` | Board-local, deduplicated display profiles; IDs are not stable across reloads |
| pad `geometryRef` | Copper paths and drill contours in pad-local coordinates |
| footprint `graphicsRef` | Footprint-local artwork paths, each with layer and net |
| `geometryMirrored` | Reflect profile Y before applying the instance angle |
| `geometryBounds` | Conservative local bounds; display/alignment hints, not a DRC result |
| `geometryIssues` | Unsupported items with source IDs where available and explicit reasons |
| `capabilities` | Independent read, render, move, rotate, flip, save and DRC support |
| `groups` | Root group UUIDs, resolved footprint members, support status and refusal reason |

Paths contain `points`, `closed`, `filled` and `width`. Coordinates and widths are decimal nanometre strings. Filled custom primitives form a union; drills subtract from copper. Curve centerlines are sampled within 250 nm plus integer rounding. Rounded stroke caps add at most 250 nm; rendered stroked boundaries use a conservative 500 nm bound, before pixel rasterization. Footprint angles and pad angles are absolute counterclockwise degrees; pad centers and artwork remain footprint-local. KiCad drill offsets move copper relative to the pad/drill position; the hole remains at that position. The original S-expression, not the display mesh, is saved. Rigid edits patch exact positions and preserve unrelated source text. Undo restores original bytes.

2D GPU instances, 3D lands/drills, hover tests and top-part overlays consume the shared profiles. Standard pads keep their batched shader path. Display tessellation is not manufacturing geometry. Package bodies and text fonts remain visual approximations.

Each capability has `supported`, `available`, `state` and `reason`. A lock disables placement availability; unsupported mirror fields disable flips without disabling safe translation. `editable=false` can coexist with `movable=true`: shape editing and rigid placement differ. Render support can be incomplete; consult `geometryIssues` and capture metadata `geometry.incomplete` before assessing an image. Chamfers, per-layer pad stacks and unknown artwork are explicitly reported. Embedded zones/images/dimensions/groups are preserved but gated for placement.

`internalDrc` covers supported shared copper profiles, including custom pads and holes. `inspect.internalDrcCoverage` lists untested IDs and reasons. DRC `coverage.complete` describes only its reported scope; it is not a completed project check. `kicadDrc` identifies the external KiCad path (`available=null` means not probed by the core); consult `pcb doctor` for installed tool availability, then run DRC at the current revision. Internal checks exclude annular-ring, mask, board-edge and custom KiCad rules. Keep full project verification on KiCad.

Known groups containing only footprints (including nested groups) accept `move`, `rotate`, `flip`, `lock`, `unlock` using the group UUID as `id`. Absolute moves position the first resolved member. Relative rotations and flips default to that member as pivot. CLI and GUI expand complete membership; incomplete, mixed, unknown, cyclic or locked groups fail atomically. Other ungrouped footprints remain usable. See [placement operations](../skills/pcb-cli/references/placement.md).

## Placement connectivity

Placement plan/diff/apply results include `connections` when footprints move or change. `endpoints` lists track/arc/via IDs, old/new positions, nets, and lost/gained/retained footprint copper IDs. `complete=false` means endpoint impact could not be verified. `netAnalysis` separately reports before/after conductive island counts for affected nets; its own complete flag must be checked. Boundary uncertainty and a bounded pair budget can leave this analysis incomplete.

`placementRouting` defaults to `fixed`. Existing copper remains fixed. `repair` adds local reconnect tracks, including at arc ends and through vias, while retaining existing tracks, branches, locks and arcs. `repairClearance` defaults to 0.2 mm and combines with net-class rules. The bounded router can refuse a placement; failure applies nothing. Reconnects share the placement’s history transaction and Undo. Net-island counts, rather than a remaining direct-contact loss on the original fixed endpoint, show whether an added reconnect restores the path.

There are at most 128 affected endpoints and 1,000 total changes in a repair transaction. Net analysis is bounded to two million shape pairs. Repair requires supported geometry, stable copper identities and one identifiable region per target pad. Disconnected pad regions are reported as unverified for automatic reconnect. Direct pad-to-pad separation is reported and needs an explicit route. It is a local search; route larger changes explicitly.

Editable zone fill is regenerated after copper/placement edits. Its cached copper is not a fixed routing obstacle. `zoneFillInvalidated` identifies that check; DRC is blocked until refill at the current revision. `zoneContacts.after=null` and `verification=refill_required` leave pad-to-zone contact unverified until then. Unknown zones and keepouts remain gated. Inspect `query --type arcs` for read-only arc IDs; their presence does not disable supported straight-track editing.

Curve/stroke regions use the existing Godot Clipper2 source for union and drill subtraction. Internal clearance uses a conservative tolerance envelope, and connectivity requires overlap of verified inner regions. Boundary cases report `geometry_tolerance`, `possibleActual` bounds and incomplete coverage; they never establish a clean check.

The broker protocol is 24 so an older core cannot silently ignore reconnect or retained-schematic intent. The product version stays 0.0.1.0. Close older editor/bridge sessions before switching builds; an incompatible older broker may remain until its idle timeout (15 minutes).
