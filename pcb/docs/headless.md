# CLI-only design and snapshot rendering

On Linux x64, place matching `pcb` and `pcb-core` executables in one directory.
No Godot, browser, display server, Python, KiCad, AI client or PCB account is required for
project creation, supported part authoring, placement/routing, internal checks,
save/recovery, BOM-only export or 2D PNG/SVG output. Fonts are embedded in the CLI;
system font installation is unnecessary. The C++ binary still needs its OS runtime libraries.
Use `scripts/build.ps1 -Target linux -Architecture x64 -NativeOnly` to build them.

```sh
export PATH="/path/to/pcb-bin:$PATH"
export PCB_STATE_DIR="/absolute/persistent/workspace/.pcb-state"
pcb doctor --json
pcb new --directory /absolute/persistent/workspace --name Example --json
pcb status /absolute/persistent/workspace/Example/Example.kicad_pcb
```

The state directory contains the local broker socket and transaction checkpoints;
it is not an AI login. Keep it with the workspace and use one directory per task
when tasks must be isolated. Without this variable the existing OS config location
is used. Retain board paths and checkpoints across process restarts; use `recover`
to write a separate recovery copy. Save final edits to project files before moving
them to another workspace. Do not run two independent brokers against the same
checkpoints. These files contain design data and should have the same access
restrictions as the project.

Use the existing leaf Skills in `skills/`; CLI JSON transactions and revisions
remain the interface for both local and hosted agents. `verify` checks intent;
internal DRC/ERC covers supported rules. Full KiCad checks and manufacturing
export require separately installed KiCad 9; zone refill needs `pcbnew`.
Missing tools never imply a passed external review. `export --format bom` works
without KiCad unless full checking is requested with `--drc`.
Use [concise CLI workflows](cli.md) for exact targets, paged reads and short
plan/apply reviews with complete reports.

For routine visual review, use `pcb shot BOARD` and open the returned `data.path`.
It generates a unique temporary PNG and compact JSON containing the revision,
path, view and warning messages. Add `--view schematic --focus U1` for circuit
detail; use `--output NEW.png` for a persistent image. No initial inspect call is
required: the same snapshot/revision checks run inside the command. Reuse a known
`--revision N` when appropriate. `render` returns the full diagnostics when needed.
The compact data contract is [shot.schema.json](../contracts/v1/shot.schema.json).

`pcb render --view pcb --output board.png --board BOARD --revision N` uses the
software backend by default. Both `pcb` and `schematic` support PNG and SVG;
`--focus UUID` and `--sheet UUID` select detail, and `--width`/`--height` set
128..4096 pixel dimensions. The same immutable scene drives both formats, including
embedded text outlines. Read geometry/text warnings; small board labels may be
omitted at overview scale. Unsupported characters are explicitly reported.
Camera fitting includes measured text bounds for the focused component, or the
entire view without focus. A focused component stays at the image center; long
pin labels shrink to a minimum of 6 px, with small text reported below 8 px.
Remaining clipping, including nearby page labels, is reported in `clippedText`
(up to 100 entries) with a warning. Increase the image width rather than treating
a truncated net name as complete.
The result data contract is [render.schema.json](../contracts/v1/render.schema.json).
Software schematics use named terminal labels for generated circuits and preserved
wire artwork for imports; text placement can differ from the desktop editor.
Source NC crosses and label collision reports are retained. Artwork IDs identify
source labels; entries lacking a source ID use a sheet/artwork index for display diagnostics.

```sh
pcb render --board BOARD --view pcb --output board.png --json
pcb render --board BOARD --view schematic --focus U1 --output u1.svg --json
```

`--backend godot` uses the snapshot player for PNG. 3D/part views select it
automatically and still need Godot plus a display driver (Xvfb/Mesa on Linux).
Only immutable JSON enters that player; no editable board path or connection is
passed. The CLI checks revisions again before publishing any backend's image.
`doctor.rendering` distinguishes software and Godot requirements; `rendererFound`
describes the optional Godot player, not the software backend or a driver test.
Hosted environments that prohibit process execution, local sockets or required
runtime libraries are not yet qualified. Automated
Linux tests establish CLI-only operation, not a Codex/Claude service certification.
