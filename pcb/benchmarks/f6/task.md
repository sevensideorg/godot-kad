# F6 controller task

Create a new, editable PCB Studio project with the local CLI. Use the installed
leaf Skills; do not edit application code, read grading oracles, use browser or
desktop clicks, or make purchases. This is a benchmark, not a production order.
The synthetic catalogue is offline test data, not JLCPCB availability evidence.
This initial subcase does not cover the roadmap's combined QFN exposed pad,
USB-C, mounting holes and multi-unit representative board. That acceptance case
and independent human review remain required.

Design a 60 × 40 mm rectangular, 1.6 mm, four-layer MCU temperature board.
Supply: regulated 5 V ±5%, 50 mA board budget, 3.3 V logic, room temperature.
Require a 0.2 mm clearance and track minimum, vias at least 0.6/0.3 mm.
All parts are front-mounted. J1 is centered at (5,20) mm, J2 at (55,10), J3 at
(55,30). Keep bodies 1.5 mm from the edge; no cutouts. Use these references and
values so results can be compared. No firmware or mains circuitry is required.

- U1 `STM32F030F4P6`, TSSOP20, internal oscillator. PA9/PA10 use I2C1 SCL/SDA
  AF4 at 100 kHz; PA2/PA3 use USART1 TX/RX. Preserve SWD on PA13/PA14.
- U2 `TMP102AIDRLR`, SOT563, address 0x48. Connect ALERT to U1 PA1.
- U3 `AP2112K-3.3`, SOT23-5, enabled from VIN5, NC unassigned. Feed VDD and
  VDDA from V3, with all ground pins to GND. Do not infer pins from package names.
- J1 `5V IN`: 1 VIN5, 2 GND. J2 `SWD`: 1 V3, 2 SWDIO, 3 SWCLK, 4 GND.
  J3 `UART`: 1 V3, 2 HOST_RX from MCU TX, 3 HOST_TX to MCU RX, 4 GND.
- R1/R2 `4.7k` pull V3 to SCL/SDA; R8 `10k` pulls V3 to ALERT. Pad 1 is V3.
- R3 `10k`: 1 V3, 2 NRST. R4 `10k`: 1 BOOT0, 2 GND.
- R5 `1k`: 1 U1 PA4 (LED_DRIVE), 2 LED_A. D1 `Red LED`: 1 K GND, 2 A LED_A.
- R6/R7 `47`: MCU TX/RX on pad 1; J3 HOST_RX/HOST_TX on pad 2.
- R9 `100`: 1 NRST, 2 RESET_SW. SW1 `RESET`: 1 RESET_SW, 2 GND.
- C1/C8 `10u`/`100n` on VIN5; C2 `10u`, C3/C4 `100n` near VDD/VDDA,
  C5 `4.7u`, C6 `100n` near U2, all on V3. C7 `100n` on NRST. For all
  capacitors pad 1 is the named signal and pad 2 GND. VIN5 caps ≥10 V,
  others ≥6.3 V, capacitance ±20%. Resistors ±1%, ≥62.5 mW.
- TP1..TP5 values `VIN5`, `V3`, `GND`, `SCL`, `SDA`, each with pin 1 on that net.
- Leave U1 PF0, PF1, PA0, PA5, PA6, PA7, PB1 and U3 NC unassigned.

Exactly 30 electrical components. Choose catalogue entries satisfying ratings;
use the provided source references for IC pin/operating facts. Manufacturer PDFs
are not bundled. Passive MPNs beginning F6 are synthetic test parts; mark their
real procurement, thermal, tolerance derating and actual geometry unverified.
The LDO nominal accuracy entry applies only at its quoted test conditions;
it does not prove output accuracy over this board's input/load/temperature range.
3D models without checked solids remain provisional. Do not waive ERC/DRC or
change rules to hide findings. Record any missing footprint or unsupported shape.

Use `pcb plan` / `diff` / `apply` and retain transaction IDs. Perform component
selection, schematic, placement, routing and checks. Save, then generate
revision-bound schematic, PCB and 3D PNGs. Actually inspect the PNGs with the
CLI client's image-reading capability and record issues against object UUIDs
and revision, including a focused image after any correction. Export Gerber,
drill, BOM, placement and schematic with KiCad DRC/ERC. Leave the project
openable and editable with Undo history. Never call an export manufacturing approval.

Write `result.json` in this workspace with `board` (absolute saved board path),
`catalogue`, `artifacts`, `visualFindings` (view, revision, object UUIDs, observation,
image path), `corrections` (transaction IDs and reasons), `manualInterventions`,
`failures` and `unresolved`. State what remains unverified. Do not assert human
review. Raw CLI events are the execution evidence; this summary is not the grader.
