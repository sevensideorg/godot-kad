# Shared snapshot views

`entry.gd` selects either the desktop Editor or `host.gd` before constructing
either scene. The snapshot host consumes only the CLI's immutable JSON and
creates the requested view. `render_job.gd` handles PNG/metadata publication;
the CLI checks revisions before publishing to the requested output path.

The schematic, assembly camera, zone, outline and silkscreen bases here are
shared by the Editor's input/panel subclasses. `board.gd` reuses the existing
GPU board view while overriding its editing overlays. Geometry, materials,
labels and coordinate transforms have one implementation. The host has no
broker, project opening, dock/settings restore or editing dialogs. Its tree
guard rejects editor/client scripts, windows and tab containers.

This is a separate render lifecycle, not a software renderer: PNGs still need
Godot and a display/graphics driver. Do not add editing commands or live-board
paths to this host. CPU-only 2D output is a subsequent stage.
