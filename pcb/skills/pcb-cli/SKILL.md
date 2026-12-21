---
name: pcb-cli
description: Coordinate a PCB Studio task spanning several design stages. For a single deliverable, select its skill directly.
---

Use the local `pcb` CLI with JSON. Match binaries to the bundle; check `schema`/`doctor` at setup or when tools change. Open only the stages needed.

Use `pcb status BOARD` for session state and `pcb get BOARD REF` for an exact part (`--pads` for pad details). Reuse returned revisions. `--brief` reduces supported command results; `--report NEW.json` retains full JSON. A brief plan/apply also saves a detailed report automatically. Review the plan's returned changes, then apply that same saved plan; `diff` is only needed for refreshed review. Open reported details when omitted fields matter.

Cloud sessions need only matching `pcb` and `pcb-core` binaries for design, internal checks and 2D PNG/SVG output. Set `PCB_STATE_DIR` to an absolute directory in the persistent workspace for session checkpoints; keep it across commands. GUI and AI-service login are not required. See [headless setup](../../docs/headless.md) for optional 3D rendering and full checks.

- [Circuit](../pcb-circuit/SKILL.md) defines intent. [Schematic](../pcb-schematic/SKILL.md) implements it.
- [Search](../pcb-part-search/SKILL.md) supplier offers and [import](../pcb-part-import/SKILL.md) authorized CAD files.
- [Author](../pcb-part-edit/SKILL.md) or revise symbols and land patterns from known dimensions.
- [Resolve](../pcb-part-resolve/SKILL.md) existing models or [build](../pcb-part-model/SKILL.md) missing ones.
- [Placement](../pcb-place/SKILL.md) precedes [routing](../pcb-route/SKILL.md).
- [Verify](../pcb-verify/SKILL.md) before and after edits. [Render](../pcb-render/SKILL.md) with `pcb shot BOARD` for visual questions. Recheck affected items after corrections.
- [Export](../pcb-export/SKILL.md) when requested.

Pass the board path, revision, affected UUIDs, artifact paths and unresolved constraints. Stop at plan review for proposals. On conflict, refresh affected state and replan. Check history before retrying an uncertain edit. See [session commands](references/commands.md) as needed.
