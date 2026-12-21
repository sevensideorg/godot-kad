# CLI-only design and snapshot rendering

On Linux x64, place matching `pcb` and `pcb-core` executables in one directory.
No Godot, display server, Python, KiCad, AI client or PCB account is required for
project creation, supported part authoring, placement/routing, internal checks,
save/recovery or BOM-only export. The C++ binary still needs its OS runtime libraries.
Use `scripts/build.ps1 -Target linux -Architecture x64 -NativeOnly` to build them.

```sh
export PATH="/path/to/pcb-bin:$PATH"
export PCB_STATE_DIR="/absolute/persistent/workspace/.pcb-state"
pcb doctor --json
pcb new --directory /absolute/persistent/workspace --name Example --json
pcb inspect --board /absolute/persistent/workspace/Example/Example.kicad_pcb --json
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

`pcb render` is optional. The source build uses Godot 4.8 with the desktop project;
the packaged player uses the same snapshot entry point. Only immutable JSON enters
the renderer, not the editable board path or broker connection. It constructs only
the requested view and shared painters, with no Editor docks/dialogs/settings.
The CLI checks the revision again before publishing the image.

PNG generation currently needs a graphics/display driver, including Xvfb and Mesa
on Linux. `doctor.rendering.requiresDisplay` is true; `rendererFound` indicates a
player was found, not that a graphics driver was tested. GPU-free software 2D
output is a later stage. Hosted environments that prohibit process execution,
local sockets or required runtime libraries are not yet qualified. Automated
Linux tests establish CLI-only operation, not a Codex/Claude service certification.
