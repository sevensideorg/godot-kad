---
name: pcb-verify
description: Compare a PCB Studio board with electrical intent, ERC, DRC and mechanical interference checks.
---

Run `pcb verify --board BOARD --revision N --input intent.json --json` with expectations from the specification. Example subset with one complete net

```json
{"nets":{"LED_A":["R1.2","D1.2"]},"values":{"R1":"1k"}}
```

Read `data.matches`, expected and actual terminals, and `ercFindings` separately. Unlisted nets and values are unchecked. A successful command can report mismatches.

Compare [DRC](../pcb-cli/references/verification.md) at the same revision and settings. Read each footprint’s `capabilities.internalDrc` separately from rendering and movement; unsupported copper requires KiCad checking. Read `coverage.complete`, `untested` and tolerance warnings; completeness applies only to the listed scope. Use `pcb doctor` for installed external tools. Use `pcb models` for STEP checks. Discard stale results. Report new, persistent, resolved and untested issues with IDs and evidence.
