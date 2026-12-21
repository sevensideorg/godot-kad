---
name: pcb-verify
description: Compare a PCB Studio board with electrical intent, ERC, DRC and mechanical interference checks.
---

Run `pcb verify --board BOARD --revision N --input intent.json --json` with expectations from the specification. Example subset with one complete net

```json
{"nets":{"LED_A":["R1.2","D1.2"]},"values":{"R1":"1k"}}
```

Read `data.matches`, expected and actual terminals, and `ercFindings` separately. Unlisted nets, values and ratings are unchecked. A successful command can report mismatches.

Optional `unused` lists existing `Ref.Pin` terminals that must stay unassigned; it does not suppress ERC.

Optional `ratings` constrains parameters in the UUID-bound sourcing catalogue (`--db PATH`); see [intent schema](../../contracts/v1/intent.schema.json). Inspect `ratingEvidence` and `unverified`: absent bindings, expired records and incompatible units cannot pass. Catalogue values need independent source review; electrical and mechanical human approval remain separate.

Compare [DRC](../pcb-cli/references/verification.md) at the same revision and settings. Read each footprint’s `capabilities.internalDrc` separately from rendering and movement; unsupported copper requires KiCad checking. Read `coverage.complete`, `untested` and tolerance warnings; completeness applies only to the listed scope. Use `pcb doctor` for installed external tools. Use `pcb models` for STEP checks. Discard stale results. Report new, persistent, resolved and untested issues with IDs and evidence.
