# F6 representative board

Use the local `pcb` CLI from your existing AI environment. It requires no PCB
account or login. Read the leaf Skills and use JSON, transaction diffs and native
revision-bound PNGs. Do not launch another model client or use desktop clicks.
This is a reproducible reference design task, not a manufacturing authorization.

Create a front-assembled, 80 × 60 mm, 1.6 mm four-layer board. Use F.Cu for local
escapes, In1.Cu for a filled GND plane, In2.Cu/B.Cu for routing. Maintain 0.2 mm
clearance and minimum track width, vias ≥0.6/0.3 mm; ground-plane clearance
0.25 mm. Four 3.2 mm NPTH mounting holes: (4,4), (76,4), (4,56), (76,56) mm.
Copper must avoid the holes and board edge. Keep component bodies within the
board except the intended edge connector. Input is USB-C 5 V ±5%, 50 mA budget,
room temperature. No USB data, USB PD, firmware or external crystal is required.

Fix these connector positions in millimetres: J1 (12,56.6), J2 (10,37), J3
(42,48), J4 (65,10), J5 (75,10), with footprint angle 0. J1's footprint PCB-edge
mark at local Y=3.4 mm aligns with board Y=60 mm.

Use these 42 electrical references: 36 BOM components and six bare test pads.

- U1 `STM32G031K8U6`, UFQFPN32 with 3.5 mm square ground EP mapped to pad33.
  Internal clock, PB6/PB7 I2C1 AF6 at100kHz, PA2/PA3 USART2, PA13/PA14 SWD.
  Leave pins19/21 unused; PA11/PA12 keep their default mapping at22/23.
- U2 `TMP75AIDR`, SOIC8, address0x48; all address pins GND. ALERT to U1 PA1.
- U3 `AP2112K-3.3`, SOT23-5, VIN/EN on VIN5, VOUT on V3, NC unassigned.
  U1 VDD/VDDA, U2 and U4 positive supplies use V3; all ground/EP pins use GND.
- U4 `LMV358IDR`, SOIC8, all three symbol units (two amps and power). Both amps
  are unity followers at VREF. Unit1 output BUF1 feeds U1 PA0 through R14;
  unit2 output BUF2 feeds TP10. Preserve their shared physical identity.
- J1 `USB-C 5V ONLY`, `USB4125-GF-A`, power-only6P. VBUS A9/B9 VIN5,
  GND A12/B12 and shell GND. A5/B5 to separate CC1/CC2 pull-downs. This external
  power port declares VIN5 and GND source/return roles, equivalent to power flags.
- J2 `SWD`, pins1..4 V3/SWDIO/SWCLK_BOOT0/GND. J3 `UART`, pins1..4
  V3/HOST_RX/HOST_TX/GND. HOST_RX is fed from MCU TX; HOST_TX feeds MCU RX.
- J4 `GPIO A`, 1×12 header: PB9,PC14,PC15,PA5,PA6,PA7,PB0,PB1,PB2,PA8,V3,GND.
  J5 `GPIO B`, 1×10: PC6,PA11,PA12,PA15,PB3,PB4,PB5,PB8,V3,GND.
- R1/R2 `4.7k`: 1 V3, 2 SCL/SDA. R3 `10k`: 1 V3, 2 NRST.
  R4 `10k`: 1 SWCLK_BOOT0, 2 GND. R5 `1k`: 1 PA4 LED_DRIVE, 2 LED_A.
  D1 `Red LED`: 1 K GND, 2 A LED_A.
- R6/R7 `47`: 1 MCU TX/RX, 2 HOST_RX/HOST_TX. R8 `10k`: 1 V3, 2 ALERT.
  R9 `100`: 1 NRST, 2 RESET_SW. SW1 `RESET`: 1 RESET_SW, 2 GND.
- R10/R11 `5.1k`: 1 CC1/CC2, 2 GND. R12 `100k`: 1 V3, 2 VREF.
  R13 `100k`: 1 VREF, 2 GND. R14 `1k`: 1 BUF1, 2 AIN.
- Capacitor pad1 signals/pad2 GND: C1 `10u` VIN5, C2 `10u` V3,
  C3/C4 `100n` V3 near MCU, C5 `4.7u` V3, C6 `100n` V3 near sensor,
  C7 `100n` NRST, C8 `100n` VIN5, C9 `100n` V3 near U4,
  C10 `1u` VREF, C11 `100n` AIN.
- TP1..TP5: VIN5,V3,GND,SCL,SDA respectively. TP10: BUF2; all pin1.

Use ±1%, ≥62.5 mW resistors; ±20% capacitors rated ≥10 V on VIN5 and ≥6.3 V
elsewhere. Read the supplied source references for actual pin mapping and
operating limits. The nominal LDO accuracy is quoted at its datasheet test
conditions only; line/load, thermal, capacitor derating, USB protection, exact
mechanical fit and procurement remain subject to independent review. Offline
F6 offers and passive MPNs are synthetic and do not establish JLCPCB stock.
Do not lower a rule to hide a footprint/route violation; report or change the part.

Use at least Controller, Power, Sensor, Analog, Headers and Control sheets.
Inspect all schematic sheets, PCB and 3D native PNGs. Map observations to UUIDs
and revision, correct any overlap/connection/placement issue, and retain the
transaction and focused image. Save and reopen without changing connectivity.
Run internal and KiCad DRC/ERC, then export Gerber, drill, BOM, placement and
schematic. Keep the design editable with Undo. Display-only models remain
provisional. Record unresolved items and never invent human signoff.

Write `result.json` with the absolute board, catalogue and artifact paths,
revision/UUID-bound visual observations, correction transactions, interventions,
failures and unresolved items. The independent grader uses separate expectations;
this summary is not proof of correctness.
