---
name: pcb-cli
description: Coordinate a PCB Studio task spanning several design stages. For a single deliverable, select its skill directly.
---

Use the local `pcb` CLI with JSON. Match `pcb version` to the bundle. Check `pcb schema` for capabilities and `pcb doctor` for dependencies. Open only the stages needed.

Cloud sessions need only matching `pcb` and `pcb-core` binaries for design, internal checks and 2D PNG/SVG output. Set `PCB_STATE_DIR` to an absolute directory in the persistent workspace for session checkpoints; keep it across commands. GUI and AI-service login are not required. See [headless setup](../../docs/headless.md) for optional 3D rendering and full checks.

- [Circuit](../pcb-circuit/SKILL.md) defines intent. [Schematic](../pcb-schematic/SKILL.md) implements it.
- [Search](../pcb-part-search/SKILL.md) supplier offers and [import](../pcb-part-import/SKILL.md) authorized CAD files.
- [Author](../pcb-part-edit/SKILL.md) or revise symbols and land patterns from known dimensions.
- [Resolve](../pcb-part-resolve/SKILL.md) existing models or [build](../pcb-part-model/SKILL.md) missing ones.
- [Placement](../pcb-place/SKILL.md) precedes [routing](../pcb-route/SKILL.md).
- [Verify](../pcb-verify/SKILL.md) before and after edits. [Render](../pcb-render/SKILL.md) with `pcb shot BOARD` for visual questions. Recheck affected items after corrections.
- [Export](../pcb-export/SKILL.md) when requested.

Pass the board path, revision, affected UUIDs, artifact paths and unresolved constraints. Stop at diff for proposals. On conflict, inspect and replan. Check history before retrying an uncertain edit. See [session commands](references/commands.md) as needed.
