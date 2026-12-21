---
name: pcb-part-import
description: Import authorized local KiCad or EasyEDA Std/Pro CAD data into a versioned PCB Studio library and verify component identities.
---

Prepare a [CAD manifest](references/import.md) with source, rights, format, id, version and local file paths. Run `pcb part import --input manifest.json --output PROJECT --json`.

Inspect the returned files and verify pins, pad numbering, polarity, units and mounting face against the manufacturer drawing. EasyEDA symbol graphics are regenerated. Pro accepts snapshots, legacy arrays or project ZIPs; select a device UUID from data.devices when ambiguous. Device imports resolve symbol/footprint references and check pin numbers. Import `readOnly` concerns shape editing; inspect the placed part’s operation capabilities before relocation. Check shared copper/hole geometry in native PCB/3D images, and inspect internal coverage and use KiCad for project DRC.

Import STEP, triangulated OBJ or dimension definitions with `pcb asset`. Inspect top/front/iso with `pcb shot --view part --asset PATH`. Keep OBJ provisional. Use the verified asset version in the catalog. Assignments remain explicit plans. Report missing models, unsupported features and any restrictions on sharing.
