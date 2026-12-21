# Create and revise parts

`pcb part` manages versioned electrical symbols and land patterns. `pcb asset` builds the optional 3D geometry. They share numbered pad positions, manufacturer/MPN and source evidence; a matching display name alone never establishes a match.

```powershell
pcb part preview --input part.json --json
pcb part create --input part.json --output PROJECT --json
pcb part show --input PROJECT/assets/cad/ID/VERSION/cad.json --json
pcb part revise --from PROJECT/assets/cad/ID/VERSION/cad.json --input patch.json --output PROJECT --json
pcb part install --input PROJECT/assets/cad/ID/VERSION/cad.json --output OTHER_PROJECT --json
```

Start with [the owned two-pin example](../examples/parts/keyed-2/part.json) and its [drawing](../examples/parts/keyed-2/drawing.svg). Fields and limits live in [author.schema.json](../contracts/v1/author.schema.json). `preview`, `create` and `revise` also accept JSON stdin. Relative evidence/model paths resolve beside the input, or beside the source `cad.json` when revising.

## Geometry and evidence

Inputs use mm at nanometre precision. Pads use canonical front coordinates, +X right and +Y down. The centred fabrication outline uses `body` width/depth. Symbol pin positions are library-local +Y up. Defaults place pins on the left at 2.54 mm pitch; provide explicit positions, angles and lengths when needed. Unit 0/omitted means unit 1.

- `pads` supplies individual rect, roundrect, circle or oval lands. Set SMD, plated through hole or NPTH. An oval drill uses `[X,Y]`; NPTH has an empty number and size equal to the drill.
- `arrays` expands count/start/step/at/pitch into editable pads. Numbering is a designer declaration, never inferred from a package name. Repeated numbered contacts share one electrical pin definition; every numbered pad needs a matching pin.
- `mask`, `paste`, margins in mm and paste ratio control openings. Ratio `-0.1` reduces by 10%. Holes do not receive paste. `pin1` identifies a numbered contact and adds a fabrication marker.
- `mounting` selects default F.Cu/B.Cu placement. Library bytes remain front canonical; the existing placement transform mirrors back-side geometry and models. The GUI preview edits canonical coordinates.

Record manufacturer, exact MPN, license, source kind and citation. Optional PDF/SVG/image/STEP/KiCad/JSON evidence is copied with its checksum. Keep confirmed and estimated categories separate; name/photo sources remain drafts. `dimensions-confirmed` means the designer supplied confirmed pads, body and pinout with no estimates. It is not electrical qualification or production approval.

Shared copper geometry checks terminal isolation and drill obstacles at 1 nm. Unsupported or tolerance-ambiguous checks fail before publication. This excludes manufacturing clearance rules, minimum annular ring, mask web and process limits. Run project KiCad DRC and review the actual fabrication rules after placement.

## Versions and reuse

Creation writes `assets/cad/ID/VERSION/`: normalized `author.json`, a KiCad symbol library, a `.pretty` footprint library, `cad.json`, and optional evidence/model files. A revision is an RFC 7396 object merge: objects merge, null removes a field, arrays replace as a whole. Supply a fresh version and keep the same ID. Existing versions are never overwritten. `show`, `revise` and `install` verify the file hashes; `install` copies a complete version without rewriting it.

```json
{"version":"2","mounting":"B.Cu","model":"/PROJECT/assets/parts/keyed-2/2/part.json"}
```

Build that optional model with `pcb asset` and [the matching owned model spec](../skills/pcb-part-model/references/keyed.json). Its origin, numbered/unnumbered sites, manufacturer, MPN and package must match. The bundle copies its mesh and manifest; a qualified solid also includes STEP. Estimates keep `model.status=visual`, while `solid` requires the existing asset qualification checks. PCB instances pin `PCBStudio.Part=ID/VERSION`, so another version cannot replace their geometry or model automatically.

Choose the bundle's library with `pcb library --library-dir VERSION/ID.pretty --package ID:ID`. Place its exact module bytes using `addFootprint`, `layer`, `model` and the definition returned by `part preview`. An inline definition is installed with the footprint in one history transaction; a failed placement installs neither. `parts.schema.json` describes that operation. Source schematic projects still use source→Sync for graph edits.

## Desktop

Open **Footprint Library → New / edit part…**. Enter evidence and dimensions, generate a row, and edit the pad/pin table. Preview uses the same native checks as the CLI. **Save fresh version** publishes into the current project. **Open cad.json…** loads a checked version; change Version before saving changes. **Use saved library** verifies/copies an external bundle into the current project, reloads its saved data, selects its exact footprint, and carries the electrical definition and mounting side into placement. One Undo removes a newly installed part and its new symbol definition together. Existing placed versions stay pinned; this step does not migrate existing footprints or bindings automatically.

For a vendor drawing or licensed CAD file, keep the real document/revision, permissions and confirmed dimensions. Use `source.kind=drawing` or `cad` and preserve the supplied source as evidence. Existing arbitrary CAD geometry uses [part import](../skills/pcb-part-import/references/import.md); parameter authoring covers the basic shapes above. No vendor geometry is included in the example or silently approximated from a name. The synthetic example has no electrical rating or production certification.

Validation evidence: [F5 verification](verification-f5.ja.md).
