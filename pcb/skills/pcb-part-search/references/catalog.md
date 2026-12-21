# Catalog and supplier selection

`catalog import` reads JSON with a parts array or CSV with matching headers. Rights are allowed, denied or unknown. Cache permission and its evidence are required for storage. Use real provider exports only with their applicable permission. The following describes synthetic test data.

Each part needs provider (file/lcsc/jlcpcb), sku, manufacturer, mpn, package, source, rights, fetchedAt and validUntil (RFC3339). Rights include commercialUse, cache, projectShare, redistribute and evidence. Optional fields include stock (null means unknown), moq, orderMultiple, currency, prices ([quantity, unitPrice] objects), assembly, service, class, setupFee, parameters and asset. Decimal prices support six places.

Only provider jlcpcb can assert assembly availability. A class is basic, extended, promotional or unknown. Store a verified D5 ID/version in asset. Updates are transactional and reject observations older than the stored observation. `catalog refresh --input FILE` imports a newly obtained export. It performs no network call.

Search requirements use quantity, provider, package, currency, service and constraints. Supply at least one electrical constraint, for example

```json
{"quantity":20,"provider":"jlcpcb","currency":"USD","service":"standard","constraints":{"resistance":{"min":0.99,"max":1.01,"unit":"kohm"}}}
```

Parameters have value and unit. Supported dimensions include V, A, ohm, F, W, Hz, mm, percent and degrees Celsius with common prefixes. See `contracts/v1/catalog.schema.json` for exact unit names. Missing parameters never satisfy a constraint. Candidate ordering considers issues, class, currency and component cost. It does not certify pin compatibility. Use [whole-BOM optimization](optimization.md) for shared quantities and Extended kinds.

A selection file contains bindings keyed by component UUID

```json
{"bindings":{"COMPONENT-UUID":{"provider":"jlcpcb","sku":"C12345","rotation":0,"rotationEvidence":"Verified package zero orientation"}}}
```

Replace the UUID and SKU using actual results. Rotation is an additive correction to KiCad 9 placement rotation on either side. Use a measured, provider-specific reference. Never assume zero for a real part.

The plan reports previous and proposed selections. Apply replaces the selection map, so retain unchanged bindings. Its board identity, revision and previous-map digest must still match. The sidecar stores manufacturer/MPN/model selections. PCB editing history and supplier-map history are separate. Save the returned previous map if rollback is needed. Bindings follow UUIDs, including after reference renumbering.

`sourcing check --boards 5 --spares 2` evaluates the current map. Spares are per distinct SKU. Read ready, issues, quantities, timestamps, price and fee flags. Monetary totals use millionths of the stated currency. Unknown fees are not zero-cost quotes.
