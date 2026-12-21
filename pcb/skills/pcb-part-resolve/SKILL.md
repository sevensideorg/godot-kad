---
name: pcb-part-resolve
description: Find a PCB Studio component model by manufacturer, exact MPN and footprint geometry. Compare connector variants and report BOM coverage.
---

Run `pcb resolve --board BOARD --revision N --json`. Read counts, warnings and per-part reasons. Match numbered pads, posts, pin 1, mounting face and connector opening against the drawing. Supply missing identity or measured constraints in the [project map](references/matching.md) only within scope.

Keep ambiguous candidates unresolved. Return the component UUID, version, differences and missing evidence. For approved STEP assignments use `setModel` with the returned step path through plan, diff and apply. Requery on conflict. Check `pcb models` and confirm unchanged nets and pads. A visual match establishes no electrical rating.
