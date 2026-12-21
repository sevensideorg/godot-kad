---
name: pcb-place
description: Plan PCB Studio footprint placement, rotation, side, locks, outlines, holes and silkscreen.
---

Use `pcb inspect --board BOARD --json` for the outline and revision. Resolve exact UUIDs with `pcb query`. Check keepouts, connectors, side, pivot, locks and clearances. Check each target’s `capabilities` for move, rotate and flip, including reasons and locks. Known footprint groups must move together. Tracks stay fixed by default. Review `connections`, including both completeness flags and affected nets. Request local reconnects explicitly with `placementRouting:"repair"`; check the added tracks and refill state.

Prepare a [placement](../pcb-cli/references/placement.md) or [mechanical](references/mechanical.md) plan. Review `pcb diff` before authorized apply. Replan on conflict. Return changed IDs, coordinates, orientation and DRC changes. Save separately if requested.
