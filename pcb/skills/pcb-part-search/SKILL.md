---
name: pcb-part-search
description: Search a local supplier catalog, compare electrical limits, prices and assembly offers, and plan JLCPCB component selections.
---

Import an authorized CSV/JSON with `pcb catalog import --input FILE --db DB`. Use `catalog search` or `show` for identity, source, rights and timestamps. Live API adapters are unavailable.

Use `pcb sourcing suggest --input requirements.json --db DB` for [electrical ranges](references/catalog.md). Review pin compatibility, service, stock, MOQ, price currency and missing fees. Expired data needs an authorized refresh.

For BOM-wide choices use [sourcing optimize](references/optimization.md). Read feasible, optimal, costScope and termination before accepting a result.

For a board, plan UUID-keyed bindings with `pcb sourcing plan --board BOARD --revision N --db DB --input selection.json --output plan.json`. Review before `sourcing apply --input plan.json` with the same board, db and revision. Replan on conflict. Run `sourcing check` and report unresolved items.
