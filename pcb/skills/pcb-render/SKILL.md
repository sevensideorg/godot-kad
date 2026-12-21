---
name: pcb-render
description: Capture and analyze a schematic, PCB layout or 3D view of the current PCB Studio session through the CLI.
---

Use `pcb inspect --board BOARD --json` for revision N, then `pcb render --board BOARD --revision N --view pcb --focus U1 --output u1.png --json`. Omit focus for an overview. Resolve ambiguous references by UUID.

PCB/schematic default to software PNG/SVG without Godot, GPU, browser or display. Use `.svg` for vector output and `--width`/`--height` (128..4096 pixels) for sizing. Read `missingGlyphs`, `smallLabelsOmitted` and `clippedText`; focus or enlarge when detail is hidden.

- `schematic` accepts `--sheet UUID`. Inspect the PNG and `textOverlaps` for reference, value, pin and net-label collisions. If `schematic.minPinFontPx` is below 8, capture the symbol with `--focus UUID` to read dense text.
- `pcb` shows copper and labels. For either 2D view convert pixels via (pixel − originPx) / pixelsPerMm.
- `3d` accepts `--angle iso` or an orthogonal view. Read model counts and warnings.
- `part` frames one component. Use `--angle top` with a board and focus for pad outlines.

For PCB/3D captures, read `geometry.incomplete` and its target IDs; a PNG alone does not establish complete geometry or DRC coverage. Curves use 250 nm tessellation plus coordinate rounding.

Requery suspected objects by ID before edits. Report image path, revision, observations and warnings. Refresh stale revisions. If rendering is unavailable, mark visual review incomplete and continue numerical checks.

`--backend godot` selects the existing snapshot player; 3D/part views use it automatically and require Godot plus a display driver (Linux: Xvfb/Mesa). Software 2D uses the same core geometry, with its own label layout and named nets. Check `pcb doctor` → `rendering` for requirements.
