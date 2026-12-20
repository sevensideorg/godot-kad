# DRC and verification

Run `pcb doctor --json` and inspect the current board revision. Before editing, use the same engine, rules and board path you will use after editing. A successful command means a report was produced. Read the counts and findings. DRC cannot establish electrical intent or guarantee manufacturability.

- `pcb drc --board $board --engine internal --clearance 0.2mm --revision $rev --json` checks supported copper on 2, 4, 6 or 8 layers. The threshold is a user-supplied minimum gap. The default is 0.2 mm. This partial check omits project rules, zones, holes, net ties and board edges. It reports different-net clearance, missing connections, open track ends and incomplete vias.
- `pcb drc --board $board --engine kicad --revision $rev --json` requires KiCad 9 and uses kicad-cli with a temporary copy of the session and same-stem .kicad_pro and .kicad_dru files. Check data.ruleFiles, version, log and ruleDigest. Missing rule files mean defaults may apply. Check project-dependent libraries and custom rules separately in the original project. Never silently substitute the internal engine.
- Both commands use committed session edits, including unsaved changes. Neither saves the original. A stale result or a revision conflict requires reinspection. The default DRC timeout is 90 seconds. Missing dependencies and invalid reports are errors. Check data.findings[].items for participant UUIDs, descriptions and reported positions as [x,y] decimal strings in nm. Some KiCad findings lack positions. The GUI DRC tab can rerun the same check and navigate results.
- Compare keys only under identical settings. These keys use the rule and participating items. A change in suggested unconnected pairs may change keys without changing the number of conductive islands. Review geometry and net names as well. Never relax a rule just to clear a finding.

Use new report paths in a private directory. Run the second line after an authorized edit.

```powershell
./skills/pcb-cli/templates/check-drc.ps1 -Board $board -Report $before -Engine internal -Clearance 0.2mm
./skills/pcb-cli/templates/check-drc.ps1 -Board $board -Report $after -Baseline $before -Engine internal -Clearance 0.2mm
```

Report new, existing and resolved findings separately. Reinspect coordinates and history after changes. Preserve both versions on external modification. See [board export](export.md) for generating files and checking the output revision.
