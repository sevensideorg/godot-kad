## Silkscreen

Use `query --type silk` for board drawings and `query --type footprints` for reference labels. Check `editable` and the footprint's `movable` and `reference.visible` flags. The CLI supplies IDs for additions. Use the current revision.

```json
{
  "baseRevision": 0,
  "operations": [
    {"op":"addSilk","kind":"text","text":"REV A","layer":"B.SilkS","position":["12mm","6mm"],"height":"1.2mm","width":"0.18mm","angle":"90"},
    {"op":"addSilk","kind":"circle","layer":"F.SilkS","position":["8mm","6mm"],"end":["8.4mm","6mm"],"width":"0.1mm","filled":true}
  ]
}
```

Use `position` and `end` for a line, opposite rectangle corners or a circle's center and rim. For `poly`, give 3–1024 distinct `points` without repeating the first. Back text is mirrored automatically. Use `updateSilk` with an ID and changed fields, or `deleteSilk` with only the ID. To reposition a reference, use `moveReference` with a footprint ID and `local` in the footprint's current axes, for example `["0mm","-3mm"]`. Returned distances are integer nm strings.

## Outlines, cutouts and mounting holes

Check `mechanicalEnabled` and `mechanical` in `inspect`. Use the current revision. The following example assumes the original Orbit board. Pass the batch to plan, review the diff and apply the returned plan. Omit IDs on creation and on setOutline so the planner supplies a fresh UUID.

```json
{
  "baseRevision": 0,
  "operations": [
    {"op":"setOutline","points":[["-4mm","-3mm"],["76mm","-3mm"],["76mm","43mm"],["-4mm","43mm"],["-4mm","15mm"],["3mm","15mm"],["3mm","7mm"],["-4mm","7mm"]],"radii":["4mm","4mm","4mm","4mm","1mm","1mm","1mm","1mm"]},
    {"op":"addCutout","position":["59mm","5mm"],"size":["3mm","8mm"]},
    {"op":"addHole","position":["0mm","1mm"],"diameter":"3.2mm"}
  ]
}
```

Supply 3–256 vertices in contour order with implicit closure. Use a single `radius` or one entry per vertex in `radii`. A positive radius requires horizontal and vertical sides. Express a notch as extra contour vertices. For an internal rectangle, position is the top left. For a non-plated drill it is the center. Use `updateCutout` or `updateHole` with the object's UUID and changed fields, or `deleteCutout` or `deleteHole` with its UUID. Refill any pending zones and run KiCad DRC. Review Edge.Cuts and the NPTH drill file before fabrication.
