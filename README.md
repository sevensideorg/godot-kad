# PCB Studio

Design a circuit, lay out a [2–8 layer PCB](pcb/docs/stackup.png) and export KiCad 9 files. PCB Studio runs on [Godot 4.8](https://github.com/godotengine/godot). The desktop editor and Go CLI share one design and undo history. Hierarchical KiCad schematics retain their source and multi-unit symbols. Create and reuse versioned parts from known dimensions. AI agents can use the local CLI and revision-bound PNGs through [leaf Skills](pcb/skills/pcb-cli/SKILL.md); no PCB login is required.

A four-layer MCU/sensor reference board: 42 components, 843 track segments and 147 vias.

![PCB layout with multilayer routing, component hierarchy and inspector](pcb/docs/readme-pcb.png)

Hierarchical schematics with component pin names and net assignments.

![Controller schematic with MCU pins and net labels](pcb/docs/readme-schematic.png)

Interactive 3D preview with copper, silkscreen and simplified component models.

![Reference board in the 3D preview with USB-C, MCU and pin headers](pcb/docs/readme-3d.png)

Captured from the current desktop editor on Linux; the alpha download targets Windows x64.

Press **F5** for [hierarchical sheets](pcb/docs/sheets.png). Choose a [symbol](pcb/docs/symbol-library.png) and its footprint, then press **N** to edit nets. Use **X** for routing, **S** for dimensions, **F6** for [STEP checks](pcb/docs/step-review.png), **F7** for DRC and **F8** for [fabrication review](pcb/docs/gerber-review.png). KiCad 9 supports [part and connection sync](pcb/docs/sync.png), full checks and export. Zone refill requires `pcbnew`. STEP and Gerber review use [optional Python packages](pcb/review-requirements.txt).

**v0.0.1.0-alpha · Windows x64** — Work on a copy. Check routing after moving or replacing parts.

## Run on Windows

Download the [Windows x64 alpha](https://github.com/sevensideorg/godot-kad/releases/tag/v0.0.1.0-alpha): choose the installer or run `PCB Studio.exe` from the portable ZIP. The installer is unsigned; physical Windows hardware validation is pending. Use **Projects → Recover copy** to restore edits to a separate board.

This alpha is intended for evaluation, not manufacturing signoff. Full DRC/ERC and manufacturing export require KiCad 9. Differential pairs, length tuning, blind/buried vias and SPICE are not yet supported. See the [current scope and roadmap](pcb/docs/alpha-plan.ja.md).

## Build from source

For cloud agents, the CLI and core support design, internal checks and 2D PNG/SVG
output without Godot or a GPU. See [CLI-only setup](pcb/docs/headless.md) and the
[development handoff](pcb/docs/handoff.md).

PCB Studio additions are MIT licensed. Godot and third-party notices are retained;
see the [license and bundled-material inventory](pcb/licenses/README.md).

Install the Visual Studio 2022 C++ tools. In PowerShell 7.3+, make sure CMake 3.22+, Go 1.24.5+, and Godot 4.8 (as `godot`) are on your PATH.

```powershell
cd pcb
.\scripts\build.ps1
godot --path desktop
```

In [Projects](pcb/docs/projects.png), choose 2, 4, 6 or 8 layers, reopen a recent project, or choose **Open sample** for Orbit. Press **Ctrl+N** to return here.

The CLI imports authorized local KiCad, EasyEDA Std and Pro part data, including selected parts from Pro project ZIPs. Custom copper and offset holes share 2D/3D geometry; supported parts can be moved, rotated and flipped without editing their shapes. Placement plans report opened contacts and can add local reconnects while keeping existing copper fixed. See the [supported formats and limits](pcb/skills/pcb-part-import/references/import.md).

[User guide (Japanese)](pcb/README.md) · [LED example](pcb/skills/pcb-cli/templates/led-board.ps1) · [AI skills](pcb/skills/pcb-cli/SKILL.md) · [CLI design benchmark](pcb/benchmarks/f6/README.md) · [CLI examples](pcb/skills/pcb-cli/references/commands.md) · [Godot license](LICENSE.txt) · [Third-party notices](pcb/licenses/)
