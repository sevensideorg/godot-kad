---
name: pcb-place
description: Plan PCB Studio footprint placement, rotation, side, locks, outlines, holes and silkscreen.
---

Reuse the current revision or read `pcb status BOARD`. Resolve exact parts with `pcb get BOARD REF`; request full inspect only for needed outline/geometry. Check keepouts, connectors, side, pivot, locks and clearances. Check each target’s `capabilities` for move, rotate and flip, including reasons and locks. Known footprint groups must move together. Tracks stay fixed by default. Review `connections`, including both completeness flags and affected nets. Request local reconnects explicitly with `placementRouting:"repair"`; check the added tracks and refill state.

Prepare a [placement](../pcb-cli/references/placement.md) or [mechanical](references/mechanical.md) plan with `--revision N --brief --output plan.json`. Review its changes and relevant reported details before authorized apply of that same file. Replan on conflict. Return changed IDs, coordinates, orientation and DRC changes. Save separately if requested.
