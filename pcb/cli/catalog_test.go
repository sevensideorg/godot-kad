package main

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"testing"
	"time"
)

func sampleOffer(sku string) catalogPart {
	stock := 100
	eligible := true
	return catalogPart{Provider: "jlcpcb", SKU: sku, Manufacturer: "Demo", MPN: "R1000", Package: "Starter:R_0805", Source: "synthetic test", Rights: permission{"allowed", "allowed", "allowed", "allowed", "MIT test data"}, FetchedAt: time.Now().UTC().Add(-time.Minute).Format(time.RFC3339), ValidUntil: time.Now().UTC().Add(time.Hour).Format(time.RFC3339), Stock: &stock, MOQ: 5, OrderMultiple: 5, Currency: "USD", Prices: []priceBreak{{1, "0.015"}, {10, "0.01"}}, Assembly: &eligible, Service: "standard", Class: "basic", Parameters: map[string]partValue{"resistance": {1000, "ohm"}}}
}
func TestCatalogLifecycle(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	db := filepath.Join(dir, "catalog.db")
	input := filepath.Join(dir, "input.json")
	p := sampleOffer("C100")
	store := func(parts ...catalogPart) obj {
		t.Helper()
		if err := writeJSON(input, obj{"parts": parts}); err != nil {
			t.Fatal(err)
		}
		r, e := importCatalog(ctx, db, input)
		if e != nil {
			t.Fatal(e)
		}
		return r
	}
	if r := store(p); r["ok"] != true {
		t.Fatal(r)
	}
	p.FetchedAt = time.Now().Add(-2 * time.Minute).UTC().Format(time.RFC3339)
	if codeOf(store(p)) != 4 {
		t.Fatal("older data accepted")
	}
	invalid := sampleOffer("C200")
	invalid.Rights.Cache = "denied"
	if codeOf(store(sampleOffer("C300"), invalid)) != 2 {
		t.Fatal("invalid rights")
	}
	rows, e := catalogItems(ctx, db, "", "", "", 100, 0)
	if e != nil || len(rows) != 1 {
		t.Fatal(rows, e)
	}
	if n, cost, ok := offerCost(rows[0], 7); !ok || n != 10 || cost != 100000 {
		t.Fatal(n, cost, ok)
	}
	x, u, e := unitValue(partValue{1, "kohm"})
	if e != nil || x != 1000 || u != "ohm" {
		t.Fatal(x, u, e)
	}
	for _, s := range []string{"-1", "1.1234567", "NaN", "1e5"} {
		if _, e := money(s); e == nil {
			t.Fatal(s)
		}
	}
	criteria := filepath.Join(dir, "criteria.json")
	writeJSON(criteria, obj{"quantity": 7, "provider": "jlcpcb", "currency": "USD", "service": "standard", "constraints": obj{"resistance": obj{"min": .99, "max": 1.01, "unit": "kohm"}}})
	r, e := suggestParts(ctx, db, criteria)
	if e != nil || len(r["data"].(obj)["candidates"].([]obj)) != 1 {
		t.Fatal(r, e)
	}
}
func TestCatalogLargeSearch(t *testing.T) {
	dir := t.TempDir()
	input := filepath.Join(dir, "large.json")
	db := filepath.Join(dir, "c.db")
	parts := make([]catalogPart, 10000)
	for i := range parts {
		parts[i] = sampleOffer(fmt.Sprintf("C%d", i+1))
	}
	b, _ := json.Marshal(obj{"parts": parts})
	os.WriteFile(input, b, 0600)
	ctx := context.Background()
	r, err := importCatalog(ctx, db, input)
	if err != nil || r["ok"] != true {
		t.Fatal(r, err)
	}
	var times []time.Duration
	for i := 0; i < 20; i++ {
		at := time.Now()
		rows, err := catalogItems(ctx, db, "R1000", "", "", 100, i*100)
		if err != nil || len(rows) != 100 {
			t.Fatal(len(rows), err)
		}
		times = append(times, time.Since(at))
	}
	sort.Slice(times, func(i, j int) bool { return times[i] < times[j] })
	t.Logf("10,000 local parts search p50=%s p95=%s", times[10], times[19])
}
