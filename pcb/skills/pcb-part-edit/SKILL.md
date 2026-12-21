---
name: pcb-part-edit
description: Create or revise a versioned PCB Studio electrical symbol and land pattern from known dimensions, then reuse it with an optional matching 3D asset.
---

1. Record exact identity, source/revision, usage terms, pin 1, origin, mounting side and estimates. Use [the authoring contract](../../docs/part-authoring.md) and its schema; do not infer dimensions or pinout from a name.
2. Run `pcb part preview`, then `create` or `revise` with a fresh version. Inspect shared copper checks, expanded pad numbers, drills and mask/paste settings. Preserve the old version.
3. For 3D, use the `pcb-part-model` leaf and link its `part.json`. Check numbered sites and `model.status`; a visual asset does not establish interference clearance.
4. Use `show`/`install` to verify and reuse the whole bundle. Review the revision-bound placement with its returned symbol definition and mounting side. Recheck KiCad DRC and report estimates, untested rules and the applied revision.
