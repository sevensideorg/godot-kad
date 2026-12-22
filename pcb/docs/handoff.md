# Development handoff

Continue on `main` in [sevensideorg/godot-kad](https://github.com/sevensideorg/godot-kad).
The upstream is `godotengine/godot`; do not push PCB Studio changes there.
The numeric version stays `0.0.1.0` until release; current downloads use
`v0.0.1.0-alpha`. Do not move the existing release tag to a newer commit implicitly.

## Goal and architecture

The main goal is AI circuit/PCB design through native CLI commands and images,
including hosted Codex/Claude environments. No PCB account, AI login or computer
use is required by the CLI. The desktop remains a Godot 4.8 editor for human use.
Go/Cobra handles the CLI; native C++ owns revision-bound design transactions,
validation and shared Undo. Software PNG/SVG output requires neither Godot nor a
GPU/browser. Chromium is not bundled. Optional 3D views still need Godot/rendering.

Use [leaf Skills](../skills/pcb-cli/SKILL.md), [headless setup](headless.md) and
[CLI output rules](cli.md). Read only the relevant leaf; avoid duplicated workflows.
The normal edit is `get BOARD REF` → `plan --revision N --brief --output plan.json`
→ review returned changes/details → `apply --input plan.json --brief`. Save is
separate. Reuse returned revisions; never silently upgrade a stale plan's revision.

## Latest implementation and remaining scope

`ec974e61bd16f8480fe13738bda6ee64cd785fd1` adds CLI simplification stages 1–2:
lightweight status, exact footprint get, paged/brief reads, full report artifacts,
revision flags and concise plan/apply receipts. Applicable plans retain generated
UUIDs, transactions and embedded library bytes. Related Skills/templates changed.
Legacy full output and broker greeting `PCB/24` remain compatible; matching new
CLI/core binaries expose `schema.data.commandViews: 1`.

[Stages 3–4](cli-simplification-plan.ja.md) remain pending: check/export summaries,
then wider Skill/template cleanup. No aggregate `check` command was added.
Do not expand this into a wholesale CLI rewrite. Windows x64 is the current
packaging target; ARM64 and external Codex/Claude trials are deferred.

## Resume and verify

Prefer a fresh clone of the fork. Build tools are Go 1.24.5+, CMake 3.22+, a C++23
compiler (Linux reference: GCC 14), and PowerShell 7.3+ for repository scripts.
Godot 4.8 is optional for CLI-only work. KiCad 9, `pcbnew`, and optional Python
review dependencies are needed only for the corresponding full checks/exports.

From the repository root:

```sh
pwsh -NoProfile -File pcb/scripts/build.ps1 -Target linux -Architecture x64 -NativeOnly
export PCB_STATE_DIR=/absolute/persistent/gdkad-state
pwsh -NoProfile -File pcb/scripts/test.ps1 -NativeOnly
```

For the full Editor suite, import the desktop with Godot and run `test.ps1` without
`-NativeOnly`. `PCB_TEST_LARGE=1` enables the 5,000-part case;
`PCB_TEST_RENDER=1` enables design rendering/handoff. Optional 3D rendering on
Linux needs a display driver (Xvfb/Mesa is sufficient in the prior environment).
Do not reuse old socket files or absolute paths from a closed Cloud instance.
Checkpoint directories are live design state: keep them when edits are unsaved,
and use explicit `save` or `recover` before relocating designs.

Linux x64 verification: Go vet, 100 top-level Go tests, the CLI-only design/PNG/SVG
case, large-board case, LED fabrication example and Editor regression passed.
Three optional cases were skipped: CadQuery STEP interference, the optional
asset geometry worker, and the opt-in Starter refill case. The final eight CLI
view/transaction cases and vet were rerun after the last output adjustment.

Representative measurements: status 542 B, get U1 1,300 B, move plan brief
3,480 B versus full 185,086 B. A 5,000-part get returned 1,243 B. These are
UTF-8 byte sizes, not tokens or performance guarantees.

## Windows packaging

Build x64 CLI/core together, then export/package through the existing scripts:

```powershell
./pcb/scripts/build.ps1 -Target windows -Architecture x64 -NativeOnly
./pcb/scripts/package.ps1 -Target windows -Architecture x64 -Suffix '-alpha'
./pcb/scripts/installer.ps1 -Bundle BUNDLE_DIRECTORY -Output NEW_SETUP.exe
```

Linux cross-builds use LLVM-MinGW on PATH; installer generation uses NSIS. Package
scripts check PE architecture, linked dependency notices and file hashes. Source
must be committed before building an installer. Preserve license notices and
matching `PCB Studio.exe`, `PCB Studio.pck`, `pcb.exe`, `pcb-core.exe`; replacing
only the GUI executable does not update CLI functionality.

The refreshed packages were built from `ec974e6` without GitHub Actions. Wine on
Linux passed Windows CLI get/plan/apply/replay/save/PNG and exported Editor headless
startup; archive contents were verified. Windows physical hardware, installer UI
and manufactured-board signoff remain unverified. Installers are unsigned.
Future release uploads are a separate action; the current rebuild did not replace
the public release assets automatically. Close the app/CLI before same-version
reinstallation. Review [release limits](alpha-plan.ja.md) before describing support.
