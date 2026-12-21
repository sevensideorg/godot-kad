---
name: pcb-export
description: Produce and review PCB Studio Gerber, drill, STEP, BOM, placement or schematic files from one board revision.
---

Check requested formats in `pcb doctor --json`. Inspect revision, fill status and unresolved checks. Use a fresh directory and the agreed formats, for example

```sh
pcb export --board BOARD --revision N --format gerber,drill --output NEW_DIR --drc --json
```

Review the [manifest](../pcb-cli/references/export.md), warnings, layer coverage, checksums and DRC findings. Reject stale results. Use `pcb plots` for Gerber review. Return paths, revision and remaining fabrication risks.

For JLCPCB use `pcb export --profile jlcpcb --board BOARD --revision N --db DB --boards 5 --output NEW_DIR --json` after sourcing check. Review jlcpcb-bom.csv, jlcpcb-cpl.csv, manifest warnings and the assembly preview. The exporter requires verified rotation corrections and sufficient current offers. Fees and physical assembly approval remain separate.
