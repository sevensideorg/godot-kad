---
name: pcb-route
description: Plan PCB Studio stackups, tracks, vias and copper zones for specified nets.
---

Read `pcb inspect --board BOARD --json` for layer order, net rules and revision. Query pad positions and existing copper by UUID. Check net codes, locks, drill sizes, return paths and clearances.

Plan [tracks and vias](../pcb-cli/references/routing.md) or [stack and zones](references/copper.md). Review `pcb diff` before authorized apply. Replan on conflict. Check refill state and DRC. Report opened connections and remaining violations. Save separately if requested.
