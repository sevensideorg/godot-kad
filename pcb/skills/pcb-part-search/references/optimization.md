# Whole-BOM optimization

Run pcb sourcing optimize --db parts.db --input bom.json --json. The operation reads one catalog snapshot and never applies a selection.

The request contains boards, spares (extra pieces per used SKU), currency, service and groups. Each group contains a unique id, quantity per board, optional package and electrical constraints, and an explicit candidates array of provider/sku objects. Use component UUIDs as group IDs when passing bindings to sourcing plan. A single candidate pins an existing selection.

The optimizer combines quantities for the same provider/SKU across groups before evaluating stock, MOQ, order multiples and price breaks. Only current, commercially allowed JLCPCB assembly offers for the requested service/currency qualify. Missing specs fail a supplied constraint. Unknown stock, currency or assembly class is rejected with a reason.

Choose objective extended to minimize the number of distinct Extended SKUs, then cost. Choose cost to minimize cost, then Extended count. Promotional parts do not count as Extended. Each SKU's setupFee is charged once when includeSetupFees is true. Unknown setup fees then reject the candidate. Otherwise costScope is parts and setup fees are excluded explicitly.

Optional budget is a decimal amount in the selected currency. Optional maxExtended limits distinct Extended SKUs. The order policy buys the minimum required quantity rounded to MOQ and order multiples. Speculative overbuying to reach a cheaper tier is outside this policy.

Example request

    {
      "boards":5,"spares":2,"currency":"USD","service":"standard",
      "objective":"extended","includeSetupFees":true,"maxNodes":1000000,
      "groups":[
        {"id":"COMPONENT-UUID-A","quantity":1,"package":"Resistor_SMD:R_0805_2012Metric",
         "constraints":{"resistance":{"min":0.99,"max":1.01,"unit":"kohm"}},
         "candidates":[{"provider":"jlcpcb","sku":"C12345"},{"provider":"jlcpcb","sku":"C67890"}]},
        {"id":"COMPONENT-UUID-B","quantity":1,
         "candidates":[{"provider":"jlcpcb","sku":"C12345"}]}
      ]
    }

Replace IDs and SKUs using inspected data. Candidate inclusion alone does not establish pin compatibility.

Read feasible, optimal, termination and costScope before using the result. Exhausted search certifies the result only within the supplied candidates, order policy and catalog snapshot. A node limit or the CLI timeout can leave a feasible result with optimal false, or no result with optimal false. Never describe the latter as an infeasible BOM. Default maxNodes is 1,000,000 with a maximum of 10,000,000. The CLI timeout also applies.

Review offers, fetchedAt, validUntil, total quantities and rejections. Transfer data.bindings into sourcing plan, retaining any unchanged project selections. Validate board revision, pin compatibility and placement orientation before apply and export. Shipping, tax and assembly approval remain separate.
