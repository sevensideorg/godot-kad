# Part specification

Start from [keyed.json](keyed.json). Coordinates are footprint-local mm, X right, Y down, Z out from the mounting face at zero. The renderer handles back placement. Declare each pad or fixing post as [number, x, y], with a string number or an empty string for unnumbered posts. Use actual source tolerance up to 0.25 mm. For edge connectors specify `opening` (+X, −X, +Y or −Y using ASCII signs) and `edgeMm` in both the spec and the board map.

Use a new id/version pair. `pcb asset` requires CadQuery via PCB_REVIEW_PYTHON. Source file paths are relative to the input JSON. Keep original sources available for revisions.

- **step** uses `source.file` for an aligned STEP or STP. Omit shapes. Check units, origin, seating plane and bounds. Qualified files retain their original bytes.
- **drawing** or **measurement** uses the citation in `source.reference`. Record drawing revision, page, tolerance and confirmed dimensions.
- **photo** uses a PNG or JPEG. Measure a top view with negligible perspective. `referencePx` gives two known points, `lengthMm` their separation and `originPx` the footprint origin. `boundsPx` is [left, top, right, bottom]. The AI supplies these observations. The CLI converts them to mm. Mark unseen geometry estimated.
- **name** supports tentative shapes only. State assumed dimensions. Never infer real scale or pinout from a name.

Example photo source and housing row for a 2.54 mm pitch

```json
{
  "source":{"kind":"photo","reference":"Top view","file":"top.png","originPx":[512,418],"referencePx":[[334,418],[691,418]],"lengthMm":2.54},
  "shapes":[{"boundsPx":[62,109,962,727],"height":1.3}]
}
```

Box dimensions are width, depth and height. Cylinder takes a diameter. Polygon uses XY vertices. Set height for cylinders, polygons and image boxes. `at` translates from the bottom plane. `holes` contains local [x,y,diameter] cuts. Repeat with count and XY pitch. Materials are body, ceramic, steel, gold and lens.

Only a drawing, measurement or STEP with confirmed body, height, origin and pads, no estimates and a valid solid produces model.step. These confirmations are supplied by the designer. They do not certify tolerances, footprint suitability or electrical function. Keep the entire version folder together when reusing a part.
