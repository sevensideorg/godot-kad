# Local CAD manifest

```json
{
  "id":"example-part","version":"1","format":"kicad",
  "source":"Author or manufacturer source URL",
  "rights":{"commercialUse":"allowed","cache":"allowed","projectShare":"unknown","redistribute":"unknown","evidence":"Applicable license or permission"},
  "files":{"symbol":"component.kicad_sym","footprint":"Example.kicad_mod"}
}
```

Paths are relative to the manifest. Only provide licensed data. Output goes under assets/cad/id/version with cad.json and file hashes. Footprints are placed in an id.pretty library and retain their original entry name. Existing versions are never replaced.

For EasyEDA Std use format easyeda-std and JSON files in files. Specify prefix for symbols. Standalone footprints require docType 4 and an explicit origin, in the current object or legacy string header.

| Shape | Conversion |
|---|---|
| PAD | Rectangle, circle, oval, ellipse and polygon. Plated/non-plated round or oval drills. Slot length, endpoints and center must agree |
| TRACK, RECT, CIRCLE | Polylines, filled rectangles and circles with source layer and dimensions |
| ARC | SVG line, circular arc and cubic curve geometry |
| TEXT | Prefix/value properties or stored glyph outlines. Hidden labels remain hidden |
| SOLIDREGION | Filled polygons or board-cutout contours |
| HOLE | Non-plated hole |
| DIMENSION | Stored dimension outlines, without editable dimension semantics |
| COPPERAREA | Footprint-local zone boundary and source clearance/thermal settings. Refill in KiCad before manufacturing |

SVG M/L/H/V/C/S/Q/T/A/Z commands, relative and repeated coordinates are supported by one parser. Circular arcs and cubic curves remain native KiCad geometry. Elliptic arcs and elliptic pads are approximated within 0.00025 mm plus coordinate rounding. Degenerate/self-intersecting polygons and malformed paths fail the entire import. Unknown shapes/layers also fail.

Footprints containing custom copper, copper graphics or board cutouts are imported and can be initially placed from the library with their geometry retained. Import readOnly describes shape editing. Placed instances expose independent move, rotate and flip capabilities; supported custom copper, offset drills and footprint artwork share the PCB/3D display profiles. Inspect geometryIssues for gaps. Undo can remove the addition or reverse placement. Supported custom copper participates in internal planar checks. KiCad project DRC remains required. The importer returns readOnly and curveToleranceMm and records them in cad.json. Raw Std JSON is preserved with its hash.

Nested board LIB records and arbitrary PCB routing/vias are outside the standalone-footprint importer.

Std symbols require docType 2 or 7. Pin numbers, names and electrical types are imported into symbol.json for defineSymbol. Rendering uses PCB Studio's generated symbol layout. Source graphics remain available in the original file. Recheck symbol-to-pad mapping with schematic/verify before circuit use.

Models use the existing pcb asset input contract. STEP retains geometry for qualifying dimensional evidence. Triangular OBJ uses mm and Z-up, ignores external material files and produces a neutral visual mesh. It never qualifies as a solid. Inspect source units and alignment explicitly.

## EasyEDA Pro

Use `format: "easyeda-pro"`, a symbol `prefix`, and local `files.symbol`, `files.footprint`, optionally `files.device`. Pro 3.x/4.x snapshots begin with DOCHEAD; records have a JSON envelope, `||`, a JSON payload, and an optional trailing `|` before the newline. Legacy 1.x document schemas from Pro 1.x/2.x use DOCTYPE followed by JSON array lines. Both enter the same geometry/pin converters. File extensions do not select the parser. The [synthetic manifest](../../../tests/fixtures/easyeda-pro/import.json) is executable:

```sh
pcb part import --input pcb/tests/fixtures/easyeda-pro/import.json --output PROJECT --json
```

Device imports require both referenced documents; Symbol and Footprint UUIDs must match their DOCHEADs. When symbol and footprint are supplied together, physical pin/pad number sets must agree. PIN names, numbers and electrical types come from ATTR records through parentId. Multipart symbols are flattened only when physical pin numbers remain unique. Power/Ground become power_in and Terminator becomes passive; verify ERC intent. Source documents, their hashes, UUIDs and device attributes remain in the version directory. Models referenced by attributes are not fetched or generated.

Complex footprints retain their KiCad geometry for placement/save, but the native preview and copper checker do not display or evaluate every primitive. Use KiCad to inspect the full geometry.

| Pro record | Conversion |
|---|---|
| PAD | Rectangle, rounded rectangle, circle, ellipse, oval and polygon; centered round/plated or non-plated oval drills; compatible mask/paste margins |
| LINE, ARC, POLY | Lines, endpoint/sweep arcs, cubic outlines, circles and rounded rectangles; L/ARC/C path commands |
| FILL | Independent solid polygon/circle/rectangle contours; curved edges are tessellated to the stated tolerance |
| STRING | Text position, size, rotation, alignment and mirroring; KiCad fonts replace Pro fonts |

Pro footprint units are mil, not Std's 10 mil. The canvas origin is subtracted and Y-up coordinates are reflected into KiCad's Y-down coordinates. Rotation remains CCW. Pro mask layers 5/6 and paste layers 7/8 are mapped explicitly. Assembly/body/marking/pin-visual layers 9/48/49/50/51 map to F.Fab, 10 to B.Fab, 13 to Dwgs.User and 14 to Cmts.User. Symbol yAxisDirection does not affect regenerated graphics. Legacy rectangle-pad corner percentages become physical radii; NAME/NUMBER attributes become pin names/numbers; the -3937 automatic-margin sentinel becomes an inherited margin. Orthogonal slot rotations are preserved. Hole offsets are irrelevant when there is no drill.

For a project/library ZIP container (`.zip`, ZIP-based `.epro` or `.elibz`), replace files with these manifest fields:

```json
{"archive":"project.zip","select":{"device":"device-uuid"}}
```

The archive must contain one project.json/device.json/symbol.json/footprint.json index, optionally under a wrapper folder. A single device is selected automatically. Ambiguous imports return an error with data.devices, data.symbols and data.footprints for choosing exact UUIDs. Titles need not be unique. select.symbol/footprint can instead import individual library documents. Device selection resolves both referenced documents; conflicting selections, missing files and DOCHEAD/filename UUID mismatches fail. Legacy document identities come from the project index and filenames. Devices stored in the index become a normalized device.json. This operation imports selected library parts; schematic sheets and board routing remain in the source archive.

The original ZIP, selected raw documents and hashes are retained. Rights must cover that cached archive. Reading stays in memory: paths are never extracted. Duplicate/unsafe paths, symlinks, CRC failures and expanded-size limits fail before publication. Limits are 64 MiB input/per entry, 256 MiB expanded and 8192 entries. Existing library versions remain immutable.

Unsupported records fail with their type/id. Remaining limits include visible footprint ATTR geometry, center-defined arcs/CARC, cubic filled copper, nested legacy fill holes, compound legacy CONNECT groups, non-solid/bridging fills, inner-layer pad stacks, offset/non-orthogonal drills, explicit thermals, asymmetric through-hole margins, change/deletion logs and multiple-document streams. Encrypted data and non-ZIP project containers are unsupported. No live API is used. Validation covers synthetic legacy/modern documents, native placement/save, KiCad 9 geometry checks and two selected parts from the MIT OpenSTM legacy project in [KiCad's interoperability fixtures](https://github.com/KiCad/kicad-source-mirror/tree/master/qa/data/pcbnew/plugins/easyedapro). This does not establish compatibility with every project or replace manufacturer-drawing checks.

Format references: [documents](https://prodocs.easyeda.com/cn/format/documents/index/), [footprint](https://prodocs.easyeda.com/cn/format/documents/footprint/), [symbol](https://prodocs.easyeda.com/cn/format/documents/symbol/), [device](https://prodocs.easyeda.com/cn/format/documents/device/).
