# 5 V indicator

Assume a 4.75–5.25 V rail, a red LED with 1.8–2.2 V forward drop over the operating range and a 2–4 mA target. Choose 1 kΩ ±5% in series.

- Minimum current = (4.75 − 2.2) / 1050 = 2.43 mA.
- Maximum current = (5.25 − 1.8) / 950 = 3.63 mA.
- Worst resistor loss = (5.25 − 1.8)² / 950 = 12.53 mW. A 0.1 W part has about 8× nominal margin before derating.

J1.2 supplies R1.1. R1.2 feeds D1.2 (A). D1.1 (K) returns to J1.1. Confirm connector orientation, actual LED limits and brightness, temperature and resistor derating against selected parts before release.

[Expected terminals](../../pcb-cli/templates/led.intent.json) · [Build a disposable example](../../pcb-cli/templates/led-board.ps1)
