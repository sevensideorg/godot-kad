---
name: pcb-render
description: Capture and analyze a schematic, PCB layout or 3D view of the current PCB Studio session through the CLI.
---

Run `pcb shot BOARD`, then open `data.path` with the image tool. Revision checks are internal; skip preliminary `inspect`. Reuse a known `--revision N`.

- Select detail with `--focus U1`, or change `--view` to `schematic`, `3d` or `part`. Part view needs focus or `--asset`.
- Output defaults to a temporary PNG; `--output NEW.png` retains it (`NEW.svg` for 2D vectors).
- Compact JSON retains revision, path, view and warnings. Read warnings; resolve ambiguous references by candidate UUID.

For IDs, coordinates or diagnostics, use `pcb render --board BOARD --output NEW.png --json` with the same view/focus. Requery objects before editing; images do not establish DRC approval.

2D needs no Godot/GPU/browser; 3D/part needs Godot and a display driver. See [setup and limits](../../docs/headless.md) if unavailable.
