---
name: pcb-route
description: Plan PCB Studio stackups, tracks, vias and copper zones for specified nets.
---

Reuse the current revision or read `pcb status BOARD` for stack/refill state. Query selected pads and copper with `--brief`; get exact parts with `get BOARD REF --pads`. Request inspect when net rules or geometry are needed. Check net codes, locks, drill sizes, return paths and clearances.

Plan [tracks and vias](../pcb-cli/references/routing.md) or [stack and zones](references/copper.md). Review the plan's changes and relevant reported details before authorized apply of the same saved plan. Replan on conflict. Known custom copper and read-only arcs participate in obstacle checks. Unknown geometry blocks unverified routes. Editable zone fill is regenerated after routing; check refill state and DRC coverage at the resulting revision. Report opened connections and remaining violations. Save separately if requested.
