## Schematics and net classes

```powershell
pcb symbols --json
pcb symbols --input $symbolLibrary --json
pcb schematic --board $board --json
pcb erc --board $board --json
pcb sync --board $board --input $sheet --output $newPlan --json
```

For a new circuit, check the package with `pcb library --package Starter:R_0805 --json`. Example operation for a fresh board

```json
{"op":"addFootprint","ref":"R1","value":"1k","package":"Starter:R_0805","model":"Resistor","position":["15mm","10mm"],"symbol":["88.9mm","50.8mm"]}
```

Sync reads a KiCad 9 root schematic. Review additions, removals, new nets and pad assignments before applying the single plan. If `data.unchanged` is true, no plan is written. Use `--keep-extra` to retain unmatched board parts. Board-only parts are protected.

Parts match by reference and pins by number. Renumbering appears as removal and addition. Resolve value, package, pin or locked-removal conflicts first. New parts need a matching footprint library and receive provisional positions in the board layout. Only sheet paths needed for new parts are imported. Existing tracks, vias and zones keep their nets. Check placement, routing and DRC after applying.

Use `defineSymbol` in a separate plan with a unique id and a definition from `pcb symbols` under data.models. This imports a single unit's pin names and electrical types. Bind an existing part with `setSymbol` or pass model and sheet on `addFootprint`. Pin numbers must match. A blank model restores automatic selection.

Use `setSheet` with name and parent to create a child. Pass its existing UUID to rename or reparent it. The root ID is an empty string. Use `deleteSheet` on a single empty leaf. Moving a part between sheets preserves board coordinates and all net assignments. Net names are global.

```json
{"baseRevision":0,"operations":[
  {"op":"setSheet","id":"7d173132-1830-49fa-8d8d-a6c6980021e0","parent":"","name":"Power"},
  {"op":"setSymbol","id":"80c2b0ae-1b15-435f-a689-763dfc6e7c48","sheet":"7d173132-1830-49fa-8d8d-a6c6980021e0","model":"Resistor"}
]}
```

Substitute the current revision and actual part UUID. Use a separate plan for each class. Width and via sizes are new routing defaults. The internal checker uses the largest applicable clearance. Inspect data.design and data.netRules for current values. Use moveSymbol for independent sheet positions and setValue for a shared part value. See `contracts/v1/design.schema.json`.

```json
{"baseRevision":0,"operations":[{"op":"setNetClass","id":"Power","nets":["GND"],"width":"0.4mm","clearance":"0.25mm","size":"0.8mm","drill":"0.4mm"}]}
```

## Nets and pad assignments

Check `netEditingEnabled`. Query nets for codes, names and usage counts. Query pads for the exact reference, pad number, pad UUID, `netEditable` and current net. Filters match substrings. Confirm the exact target before editing. The following plan input targets the original Orbit sample.

```json
{"baseRevision":0,"operations":[
  {"op":"addNet","id":"5","name":"LED_CTRL"},
  {"op":"assignPadNet","id":"0297b4d7-5295-5995-843e-fc021970f29a","net":"5"}
]}
```

Keep manual net operations in a separate plan. Generated sync plans can combine part changes with `addNet` and `assignPadNet`. Omit the code on `addNet` for automatic numbering or provide an unused positive code when assigning pads in the same plan. Use `renameNet` with id and name to preserve the code. Use an empty net string on `assignPadNet` to detach a pad. Use `deleteNet` with id only after all references are removed. Code 0 is reserved. The internal schematic shares pad assignments. External files and KiCad rule settings stay untouched. Recheck routing, zone fills and DRC after changes. See `contracts/v1/nets.schema.json`.
