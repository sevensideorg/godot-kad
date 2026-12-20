---
name: pcb-cli
description: Create 2/4/6/8-layer KiCad 9 projects, edit layer stacks, inspect local boards, search footprint libraries, edit nets and pad assignments, review or apply part additions, duplicates, deletions, placement, rotation, side changes, locking, manual routing, via edits, board outlines, mounting holes and copper zones with PCB Studio 0.0.1.0. Use for symbol libraries, hierarchical sheets, schematic sync, ERC, net classes, KiCad 9 DRC, fabrication and assembly files, shared history and round-trip verification.
---

Use the matching pcb executable. Start with [commands](references/commands.md).
Read [placement](references/placement.md) before planning and [verification](references/verification.md) before editing.

Read [board export](references/export.md) before generating files.

1. Run version, schema and doctor. Proceed only with matching capabilities.
2. Inspect revision, units, layer, locks, net membership and available constraints. Query stable IDs.
3. Record baseline findings. Do not infer electrical intent or relax rules.
4. Prepare only authorized operations. Inspect the semantic diff and report affected IDs.
5. Apply only with authorization. Requery on conflict. If the result is uncertain, inspect history before any further mutation.
6. Reinspect, save only within scope, revalidate and separate existing issues from new ones.

Read [routing](references/routing.md) for requests involving tracks or vias. Never claim missing checks passed.
