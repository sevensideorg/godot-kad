---
name: pcb-circuit
description: Turn electrical requirements into a circuit topology, component values, ratings and expected terminal connections for PCB Studio.
---

1. Separate specified limits from assumptions for rails, loads, transients, I/O, tolerances and space. Trace each current path through its return. Check polarity, startup and worst-case dissipation.
2. Match actual datasheet pin numbers and package variants against `pcb symbols --json` and `pcb library --package NAME --json`. Leave unsupported choices open.
3. Before editing, write an independent intent JSON for `pcb verify --input`. List every terminal on each checked net as Ref.Pin and optional exact value strings.
4. Return the BOM with calculations, source and margin for each rating, intent path and unresolved conditions.

[5 V indicator example](references/indicator.md)
