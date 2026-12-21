# PCB Studio 0.0.1.0-alpha

A Windows desktop PCB editor with a local Go CLI for AI-assisted design.
The CLI needs no account or login. Alpha software: use copies of your projects.

Run `PCB Studio.exe`, or use the Start menu shortcut after installing the EXE.
The x64 download contains matching native GUI, CLI and core binaries.
No Go toolchain, Godot editor or PowerShell installation is needed to launch them.

For AI agents, open `skills/pcb-cli/SKILL.md` and invoke `pcb.exe` in this folder.
It supports JSON transactions, shared Undo and revision-bound PNG/SVG output.
2D output needs no Godot runtime, GPU, browser or display server.
Chromium is neither bundled nor required.
For example: `pcb.exe version --json` and `pcb.exe --help`.
PowerShell example scripts and the optional ZIP installer need PowerShell 7.3+.

KiCad 9 is required for full DRC, manufacturing export and schematic import.
Zone refill additionally needs KiCad's `pcbnew` Python module. STEP and Gerber
review use the optional packages listed in `review-requirements.txt`.
These dependencies and vendor component libraries are not bundled.

The verified reference is a 42-reference, four-layer MCU/sensor design. This
alpha targets low-speed boards; differential pairs, length tuning and blind/buried
vias are not implemented. Imported schematic wiring is edited in its source and
synchronized. Generated 3D packages are approximate. JLCPCB offers are currently
imported from authorized files, not a live supplier API.

Linux regression and cross-build evidence are included under `docs/`.
Windows physical-device and manufactured-board validation remain pending;
ARM64 is not included in this release. Installers are unsigned. Verify downloads against the
release checksums. This alpha is not a manufacturing signoff.

The EXE installs per user without elevation. Versions install side by side.
Uninstall removes listed application files and leaves unknown files and user data.
Save designs outside the installation folder. Close the app and CLI sessions
before reinstalling the same build.

See `User-Guide.ja.md`, `docs/alpha-plan.ja.md`, `docs/verification-display.ja.md`
and `licenses/` for capabilities, limitations, verification and notices.

PCB Studio additions are MIT licensed. Godot and bundled dependencies retain
their own notices; see `licenses/README.md` for the inventory and license texts.
