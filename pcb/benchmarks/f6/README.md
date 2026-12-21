# F6 CLI design benchmark

Status: infrastructure and scripted smoke regression implemented. **F6 acceptance
is pending:** independent Claude/Codex controller runs and electrical/mechanical
human reviews have not completed. See [verification](../../docs/verification-f6.ja.md).

`task.md` specifies an initial 30-part, four-layer MCU/temperature subcase.
The roadmap's combined QFN exposed pad, USB-C, mounting-hole and multi-unit
representative board still needs a complete case and trial. The endpoint,
value, unused-pin and rating oracle was written before model output; it is not
generated from a candidate. `sources.json` pins manufacturer documents and the
limits of that check. `offers.json` is authored offline test data with deliberately
underrated alternatives; it is not JLCPCB stock, pricing or part qualification.
Manufacturer PDFs and third-party CAD libraries are not redistributed here.

Use Python 3.9+, the built `pcb`/`pcb-core`, PowerShell 7.3+, Godot 4.8, KiCad 9
and an available renderer/display. Start in the repository root. Every evidence
destination must be new. Keep raw model logs private until checked for secrets.

```sh
# Deterministic three-part, four-layer smoke baseline, not an AI trial.
python3 pcb/benchmarks/f6/benchmark.py reference --pcb pcb/out/pcb --output pcb/out/f6-reference

# Actual clients, separately authenticated in their supported CLI environment.
python3 pcb/benchmarks/f6/benchmark.py trial --agent codex --model MODEL_ID --pcb pcb/out/pcb --output pcb/out/f6-codex
python3 pcb/benchmarks/f6/benchmark.py trial --agent claude --model MODEL_ID --pcb pcb/out/pcb --output pcb/out/f6-claude

# Run independently against each submitted saved board; ignores candidate DBs.
python3 pcb/benchmarks/f6/benchmark.py grade --pcb pcb/out/pcb --board BOARD --output pcb/out/f6-grade
```

`trial` stages a separate native runtime, Skills, contracts, task and catalogue;
it does not copy the oracle. It records the requested model, CLI version, exact
prompt, input hashes, raw events, exit status and time limit. Tool permission or
authentication failures remain failures; the runner never bypasses client
permissions. The adapters need authenticated real-client validation. Review the
trace to record the observed model, corrections, actual image reading and manual
interventions; those are not inferred from the agent's final response. Do not
count a preflight or scripted reference as a completed model design.

`grade` uses a fresh catalogue built from the pinned offers. It checks intent,
ratings, part set, rectangular outline/stack, connector positions and track/via
minimums, internal coverage, KiCad DRC/ERC, every schematic sheet and PCB/3D PNG
UUID map and schematic text-overlap check, export hashes and revision stability. Findings or missing dependencies
produce a non-pass report. `automatedPass` covers only these checks. Body/edge
clearance, load/thermal/derating, exact solids and human approval remain untested;
intentional unused pins do not silently suppress ERC findings. Reports never
authorize manufacturing or claim full F6 acceptance.

Compare the two controller reports only when their oracle/offer hashes match.
Keep failures, unresolved checks and the actual interventions alongside the
artifacts. Independent human review must cite the same board revision and output
hashes, reviewer, scope and disposition. A pending review stays pending.

For the negative grading regression, set `PCB_CLI` to the built executable and
`PCB_TEST_RENDER=1`, then run `python3 -m unittest discover -s pcb/benchmarks/f6`.
The native handoff test is `tests/ai_handoff.gd`: pass a new path ending in
`-handoff-test.kicad_pcb`, a saved board, and its recorded PCB render response.
It resolves PNG UUIDs in the editor, edits the selected part and verifies Undo.
