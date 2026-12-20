# PCB Studio

PCB Studio is a Windows-first editor for KiCad 9 boards built on [Godot 4.8](https://github.com/godotengine/godot). The desktop app and the `pcb` CLI share one board session and undo history.

![Live clearance warning over a GND pour on the Orbit sample board](pcb/docs/zone-guides.png)

Use **A** to [find and place footprints](pcb/docs/library.png), **O** for [board outlines and mounting holes](pcb/docs/outline.png), **S** for [silkscreen](pcb/docs/silk.png), **Z** for [copper zones](pcb/docs/zones.png) and **J** to jump to a clearance warning. Use **F6** for 3D, **F7** for design checks and **F8** for Gerber, Excellon and board-only STEP exports. Full DRC and exports require KiCad 9. Zone refill uses its Python module `pcbnew`.

**v0.0.1.0 preview · Windows x64 and ARM64** — Work on a copy. Press **N** to [edit nets and assign pads](pcb/docs/nets.png) on new or existing parts. Moving or deleting a part leaves its tracks in place.

## Run on Windows

Install the Visual Studio 2022 C++ tools. In PowerShell 7.3+, make sure CMake 3.22+, Go 1.24.5+, and Godot 4.8 (as `godot`) are on your PATH.

```powershell
cd pcb
.\scripts\build.ps1
godot --path desktop
```

In [Projects](pcb/docs/projects.png), create a two-layer board, reopen a recent project, or choose **Open sample** for Orbit. Press **Ctrl+N** to return here.

[User guide (Japanese)](pcb/README.md) · [CLI examples](pcb/skills/pcb-cli/references/commands.md) · [Godot license](LICENSE.txt) · [Third-party notices](pcb/licenses/)
