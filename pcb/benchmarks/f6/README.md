# F6 CLI design benchmark

The local `pcb` CLI needs no account or login. An existing Codex/Claude session
can use its leaf Skills, JSON transactions and native PNGs directly. External
client comparisons are deferred by the user; `prepare` never launches a model
client. Human electrical/mechanical approval and hardware testing remain pending.
See [verification](../../docs/verification-f6.ja.md).

The `representative` case contains 42 electrical references (36 BOM components,
six bare test pads), a four-layer MCU/sensor board, QFN ground EP, USB-C power,
four mounting holes and a three-unit dual amplifier. `representative/task.md`
is public input; the independent endpoint/value/unused/rating oracle is separate.
`representative/build.py` constructs a scripted baseline through the public CLI
and replays fixed reference routing. It is neither an autorouter nor an AI trial.
The older 30-part `controller` and three-part `smoke` cases remain available.

Use Python 3.9+, built `pcb`/`pcb-core`, PowerShell 7.3+, Godot 4.8, KiCad 9,
installed KiCad symbol/footprint libraries, and a renderer/display. Start at the
repository root; every output destination must be new.

```sh
# Stage tools, Skills, public task and synthetic catalogue for the current AI.
python3 pcb/benchmarks/f6/benchmark.py prepare --case representative --pcb pcb/out/pcb --output pcb/out/f6-work

# Reproduce the scripted reference. Set the installed KiCad data root.
python3 pcb/benchmarks/f6/benchmark.py reference --case representative --libraries /usr/share/kicad --pcb pcb/out/pcb --output pcb/out/f6-reference

# Independently grade a saved candidate, using pinned offers rather than its DB.
python3 pcb/benchmarks/f6/benchmark.py grade --case representative --pcb pcb/out/pcb --board BOARD --output pcb/out/f6-grade
```

For a nonstandard library location, set `PCB_FOOTPRINT_DIR` for prepare/grade.
`prepare` copies native tools, Skills, contracts and public inputs, not the oracle
or reference geometry. `input.json` records input hashes; `prepared.json` records
that no login or model launch is required. The optional `trial --agent ...
--model ...` adapters are retained for later client comparisons, which require
separate authorization and an available client environment. Do not count a
scripted reference as model design or invent observations/interventions.

`grade` checks identities, endpoints, values, unused terminals, ratings, stack,
outline, connector/hole placement, EP, physical multi-unit identity, filled GND
plane, track/via minimums and unmodified default KiCad project rules. It checks
all schematic sheets and PCB/3D PNG UUID maps, text overlap, KiCad DRC/ERC,
BOM/CPL references/quantities, export hashes and revision stability. Preflight
failures stop before rendering/export. Incomplete internal geometry coverage is
retained verbatim: only clearance warnings at the geometry tolerance boundary
can be cross-checked by clean, same-revision KiCad DRC. They are never relabeled
as complete internal coverage. The export's existing-fill reminder is preserved
and accounted for only with a filled plane and the matching clean rule digest.
Other warnings fail grading.

Manufacturer document URLs/revisions/hashes are pinned in `sources.json`; PDFs
and vendor CAD libraries are not redistributed. Offers and passive MPNs are
synthetic offline test data, not JLCPCB inventory, pricing or qualification.
`automatedPass` does not approve manufacture, thermal/load behavior, exact model
solids, mechanical fit or electrical safety. Independent reviews must cite the
same revision and output hashes; pending reviews stay pending.

Run smoke/negative integration tests with `PCB_CLI` and `PCB_TEST_RENDER=1`:
`python3 -m unittest discover -s pcb/benchmarks/f6`. Set `PCB_F6_REPRESENTATIVE`
to a saved passing representative board to also test same-package identity swaps,
mechanical changes and isolated staging. `tests/ai_handoff.gd` takes a new path
ending in `-handoff-test.kicad_pcb`, a saved board and its recorded PCB render
response. It resolves PNG UUIDs in the editor, edits a part and verifies Undo.
