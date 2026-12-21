# Project model selection

`pcb resolve` reads the board, sibling `assets/parts/ID/VERSION/part.json` files and an optional map named after the board, e.g. `Beacon.parts.json`. Keys are references. The map can add missing Manufacturer and MPN properties or select a specific version.

```json
{
  "J1": {"manufacturer":"Demo","mpn":"K2","asset":"keyed-2/2"},
  "J2": {"manufacturer":"Example","mpn":"USB-16-A","opening":"-X","edgeMm":6}
}
```

An explicit STEP assignment takes priority. Identity requires both exact strings. A version pin resolves multiple matches. Never substitute a similar MPN. Check rejected candidates for pad numbering, local centers and mounting posts. USB parts require the local opening direction and footprint-origin distance to the edge in mm. The CLI also checks the installed pose for a single rectangular outline. Measure other outlines separately.

Counts omit DNP and non-BOM parts. `assigned` identifies explicit selections, `exact` an identity match with declared dimensions, `standard` a nominal land-pattern match, `provisional` an estimate and `unresolved` a conflict or missing geometry. Check `solid` and the actual STEP report separately. Only assigned STEP files participate in interference checks.
