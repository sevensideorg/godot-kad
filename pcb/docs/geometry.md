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

`internalDrc` covers the existing simple copper subset, independently of display and placement. It is not a completed board check. `kicadDrc` identifies the external KiCad path (`available=null` means not probed by the core); consult `pcb doctor` for installed tool availability, then run DRC at the current revision. F1/F2 do not extend the internal DRC geometry or move tracks with parts.

Known groups containing only footprints (including nested groups) accept `move`, `rotate`, `flip`, `lock`, `unlock` using the group UUID as `id`. Absolute moves position the first resolved member. Relative rotations and flips default to that member as pivot. CLI and GUI expand complete membership; incomplete, mixed, unknown, cyclic or locked groups fail atomically. Other ungrouped footprints remain usable. See [placement operations](../skills/pcb-cli/references/placement.md).
