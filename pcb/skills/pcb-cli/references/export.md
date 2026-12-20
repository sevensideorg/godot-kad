# Board export

Use the matching PCB Studio CLI. Run doctor and confirm data.kicadCli.exports for each requested format. KiCad 9 must be installed locally. Inspect the current board and bind --revision to the returned revision. The snapshot includes unsaved, committed edits. The source board is untouched.

```powershell
pcb export --board $board --revision $revision --format gerber,drill,step --output $newFolder --drc --json --non-interactive
```

Choose a fresh output directory under an existing parent. Formats are comma-separated without spaces. Omit --format for gerber,drill,step. Add bom,pos,schematic as needed. A job uses an isolated temporary copy including same-stem project and rule files. The default timeout is 180 seconds. On cancellation or an ambiguous result, check for manifest.json before retrying.

- Gerber X2 uses enabled copper, mask, paste, silkscreen and outline layers. Review missing layers and ensure zone fills are current.
- Excellon uses metric coordinates with separate plated and non-plated drill files.
- STEP contains the board body and holes. No component models are included.
- bom groups populated parts by value and footprint. pos includes KiCad placement, rotation and side in a metric CSV. Both omit DNP parts.
- schematic writes a root file, a file per child sheet and a project symbol library. Keep the files together. KiCad reads the root file back to verify component paths and connections. With --drc, inspect erc.json as well.
- --drc includes the KiCad JSON report from the same copy. Inspect all findings. Successful generation permits DRC violations. A null drc means the report was omitted.

The PowerShell helper inspects and verifies the board identity, revision and file checksums.

```powershell
./skills/pcb-cli/templates/export-board.ps1 -Board $board -OutputDirectory $newFolder -Format gerber,drill -IncludeDrc
```

Read warnings, ruleFiles and stale before using any files. Report the target revision and distinguish outdated results. Check output geometry and settings in independent viewers and with the fabricator. Do not treat a successful export as fabrication approval.
