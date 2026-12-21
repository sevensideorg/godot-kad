---
name: pcb-schematic
description: Build or change PCB Studio schematics, symbol mappings, sheets, nets and pad assignments, or sync a KiCad schematic.
---

1. Start with `pcb new --help` for a new project. Read `pcb schematic --board BOARD --json` and distinguish unit `id` from shared `footprint`, then match symbol pin numbers to actual pad UUIDs and design intent. Check locks and editable flags. For generated sheets, place symbol connection points on the project grid (default 1.27 mm) to avoid KiCad off-grid warnings.
2. Use [symbol and net operations](references/connections.md) or `pcb sync --input ROOT.kicad_sch` for external sheets. Inspect removals, replacements, net scopes and retained copper. Keep imported wiring edits on the source→Sync path.
3. Use `pcb plan` at the observed revision, then `diff`. Apply only authorized plans. Requery IDs after additions or conflicts before assigning nets.
4. Return the diff or applied revision, `pcb verify` and ERC findings, and affected routing. Save explicitly only in scope.
