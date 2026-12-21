# Schematics and round trips

The product version remains `0.0.1.0`. The schematic document contract is version 1; broker protocol 24 prevents older cores from ignoring retained-document transactions.

`pcb schematic --board BOARD --json` returns:

| Field | Meaning |
| --- | --- |
| `symbols[].id` | Schematic unit instance UUID; use for `moveSymbol` and image focus |
| `symbols[].footprint` | Shared physical footprint UUID; use for PCB placement, values and references |
| `symbols[].unit` | Unit number, including separate power units |
| `symbols[].definitionRef` | Entry in the deduplicated `definitions` table |
| `pins[].offset`, `tip` | Transformed pin endpoints in screen-local nm; symbol rotation and mirroring are applied |
| `netScopes` | Board net codes with explicit label names and local/global/hierarchical scope hints (implicit nets retain their resolved identity); connectivity comes from KiCad's resolved netlist |
| `artwork` | Per-page wires, junctions, labels, text and sheet outlines |
| `project` | Retained source documents and their page/symbol associations, or null for generated circuits |

Symbol libraries retain resolved KiCad definitions, pin positions, lengths, electrical types and unit membership. Drawings share one representation between catalog previews and the schematic view. Export reuses original library primitives rather than exporting the display tessellation. Built-in symbols retain the existing compact definitions.

## Import and edit

Use `pcb sync --input ROOT.kicad_sch --board BOARD --output PLAN --json`, review the plan, then apply it at the observed revision. First imports match references and numbered pins. Retained projects subsequently match sheet paths and symbol UUIDs, so a reference/value change preserves the footprint UUID, pose and copper. Conflicting references across units fail before a removal is proposed. Footprint-package changes still require an explicit, verified replacement.

Local labels keep KiCad's qualified net identities, so `/Left/SIG` and `/Right/SIG` stay separate. Global labels, power connections and hierarchy ports use KiCad's resolved graph. Matching never depends on transient net codes or pad order. Existing simple generated circuits keep the original net-assignment workflow.

Imported document bytes live in `PCBStudio.Design.v1` alongside page and unit-to-footprint associations. Child filenames are normalized to document UUIDs; source files are never overwritten. Embedded definitions, unrelated artwork and wires remain in the document. Source projects are bounded to 8 MiB, 256 pages, depth 16 and 4,096 symbol instances. Missing children, cycles, ambiguous pins and unresolved inherited/alternate-body definitions are refused.

`moveSymbol` moves one unit independently of the physical footprint. Export patches its position, properties and directly attached wire/label endpoints. Reused sheet documents cannot receive conflicting per-instance edits. `setValue` and `setReference` address the physical footprint and update its exported units together. These changes share existing revision checks, history and Undo. A later source synchronization supersedes saved symbol-position overrides; Undo restores them.

Edit wiring or hierarchy in the source schematic, then Sync. Imported wiring is not rewritten from a new set of board net names. A board-only reassignment that no longer matches the retained graph causes schematic export to fail before the destination is published. The GUI disables source hierarchy reassignment and directs connection edits back to Sync.

## Validation and images

Every schematic export is re-read by KiCad and checked against numbered terminals, values and packages before publication. Multiple units contribute one BOM item. `--drc` also includes KiCad ERC; internal ERC remains a basic electrical check, not a substitute for KiCad ERC or design review.

Use `pcb render --view schematic --sheet SHEET_UUID --board BOARD --output NEW.png --json`. For a multi-unit reference, choose an instance UUID from `symbols` instead of an ambiguous reference. Image metadata identifies both the unit and its physical footprint. PNG/SVG use software rendering by default, without Godot, GPU or a display; see [headless setup](headless.md).

The desktop viewer connects generated circuits directly where routes are unambiguous. Software output uses named terminal labels throughout. Imported source wiring uses retained paths. Stacked identical pins share one label with their terminal numbers. Symbol bounds and pin directions determine text placement without moving electrical endpoints.

`textOverlaps` includes visible reference, value, pin and net labels. `schematic.minPinFontPx` warns when an overview makes pin text small; use `--focus UUID` for a readable, centered capture. It is a display check, not connectivity verification.

The viewer covers symbol strokes, pin geometry, wires, junctions, labels and text. Text fonts and curve sampling are display approximations. Other source artwork is preserved even when it is outside this rendering subset; `geometryComplete` and image `schematic.incompleteSymbols` identify unsupported symbol strokes. Source-only symbols are read-only. Full graphical wiring, bus editing, alternate-body conversion and inherited-library resolution remain outside this step.

See [F4 verification](verification-f4.ja.md) and [the plan contract](../contracts/v1/design.schema.json).
