---
name: pcb-part-model
description: Build, revise and inspect a reusable PCB Studio 3D asset from a STEP file, drawing, photo, measurements or a custom part description.
---

1. Inspect the supplied evidence. Record source, usage rights, scale, origin, mounting face, pin 1 and unknowns. For a photo, measure a known span in pixels. Keep inferred heights provisional.
2. Prepare a [shape specification](references/geometry.md). Run `pcb asset --input spec.json --directory PROJECT --json` with a fresh version.
3. Run `pcb shot --view part --asset PATH` and open `data.path`. Repeat with `--angle front` and `--angle top`. Add `--board BOARD --revision N --focus REF` to overlay real pads on top.
4. Return the versioned path, dimensional checks, estimates and missing measurements. Keep assignment and library publication separate.
