package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestIntentUnitsAndUnused(t *testing.T) {
	pin := func(n, net string) obj { return obj{"number": n, "net": net, "name": net} }
	unit := func(pins ...any) obj {
		return obj{"id": "unit", "footprint": "physical", "ref": "U1", "value": "Dual", "pins": pins}
	}
	a, b := unit(pin("1", "A"), pin("8", "VCC")), unit(pin("2", ""), pin("8", "VCC"))
	check := func(in obj) obj { return checkIntent(obj{"ok": true, "data": obj{"symbols": []any{a, b}}}, in) }
	intent := obj{"nets": obj{"A": []any{"U1.1"}, "VCC": []any{"U1.8"}}, "unused": []any{"U1.2"}}
	if r := check(intent); r["ok"] != true || r["data"].(obj)["matches"] != true {
		t.Fatal(r)
	}
	for _, unused := range []any{nil, []any{"U1.1"}, []any{"U1.2", "U1.2"}, []any{"U1"}} {
		bad := obj{"nets": intent["nets"], "unused": unused}
		if codeOf(check(bad)) != 2 {
			t.Fatal(bad)
		}
	}
	for _, terminal := range []string{"U1.9", "U1.8"} {
		r := check(obj{"nets": obj{"A": []any{"U1.1"}}, "unused": []any{terminal}})
		if r["data"].(obj)["matches"] != false {
			t.Fatal(r)
		}
	}
	b["pins"] = []any{pin("8", "OTHER")}
	if codeOf(check(intent)) != 5 {
		t.Fatal("conflicting common pin accepted")
	}
	b["footprint"] = "another physical part"
	if codeOf(check(intent)) != 5 {
		t.Fatal("duplicate reference accepted")
	}
}

func TestVerifyRatings(t *testing.T) {
	for path, want := range map[string]string{"C:/Parts data/catalog.db": "file:///C:/Parts%20data/catalog.db?mode=ro", "/tmp/parts data.db": "file:///tmp/parts%20data.db?mode=ro"} {
		if got := readOnlyCatalogURI(path); got != want {
			t.Fatal(got, want)
		}
	}
	board, before, run := boardFixture(t)
	snap := run(0, nil, "inspect")["data"].(obj)
	// This fixture only isolates the rating verifier; the benchmark oracle is a
	// separate, reviewed requirements file rather than this derived test setup.
	nets := obj{}
	for _, raw := range snap["circuit"].(obj)["symbols"].([]any) {
		s := raw.(obj)
		for _, raw := range s["pins"].([]any) {
			p := raw.(obj)
			if p["net"] != "" {
				name := p["name"].(string)
				pins, _ := nets[name].([]any)
				nets[name] = append(pins, s["ref"].(string)+"."+p["number"].(string))
			}
		}
	}
	var fp obj
	for _, raw := range snap["footprints"].([]any) {
		p := raw.(obj)
		if p["ref"] == "R1" {
			fp = p
		}
	}
	if fp == nil {
		t.Fatal("missing resistor fixture")
	}
	dir := filepath.Dir(board)
	db, input := filepath.Join(dir, "部品 data", "catalog.db"), filepath.Join(dir, "parts.json")
	offer := sampleOffer("C100")
	offer.Package = fp["package"].(string)
	for key, target := range map[string]*string{"manufacturer": &offer.Manufacturer, "mpn": &offer.MPN} {
		if v := stringValue(fp, key); v != "" {
			*target = v
		}
	}
	offer.Parameters["power"] = partValue{125, "mW"}
	store := func() {
		t.Helper()
		if e := writeJSON(input, obj{"parts": []catalogPart{offer}}); e != nil {
			t.Fatal(e)
		}
		r, e := importCatalog(context.Background(), db, input)
		if e != nil || r["ok"] != true {
			t.Fatal(r, e)
		}
	}
	binding := supplyBinding{Provider: offer.Provider, SKU: offer.SKU, Manufacturer: offer.Manufacturer, MPN: offer.MPN}
	bindings := supplyMap{fp["id"].(string): binding}
	if e := writeJSON(sourcingPath(board), bindings); e != nil {
		t.Fatal(e)
	}
	intent := obj{"nets": nets, "ratings": obj{"R1": obj{"power": obj{"min": .1, "unit": "W"}}}}
	verify := func() obj {
		t.Helper()
		return run(0, intent, "verify", "--revision", "0", "--input", "-", "--db", db)["data"].(obj)
	}
	store()
	if r := verify(); r["matches"] != true || len(r["ratingEvidence"].([]any)) != 1 || len(r["unverified"].([]any)) != 0 {
		t.Fatal(r)
	}
	for _, tc := range []struct {
		name    string
		change  func()
		unknown bool
	}{
		{"underrated", func() { offer.Parameters["power"] = partValue{50, "mW"} }, false},
		{"missing", func() { delete(offer.Parameters, "power") }, true},
		{"unit", func() { offer.Parameters["power"] = partValue{125, "V"} }, true},
		{"expired", func() {
			offer.Parameters["power"] = partValue{125, "mW"}
			offer.FetchedAt = time.Now().Add(-2 * time.Hour).UTC().Format(time.RFC3339)
			offer.ValidUntil = time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)
		}, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			tc.change()
			if tc.name == "expired" {
				os.Remove(db)
			}
			store()
			r := verify()
			if r["matches"] != false || (len(r["unverified"].([]any)) > 0) != tc.unknown {
				t.Fatal(r)
			}
		})
	}
	// A missing database or binding cannot silently waive the requested rating.
	missing := filepath.Join(dir, "missing.db")
	r := run(0, intent, "verify", "--input", "-", "--db", missing)["data"].(obj)
	if r["matches"] != false || len(r["unverified"].([]any)) != 1 {
		t.Fatal(r)
	}
	if _, e := os.Stat(missing); !os.IsNotExist(e) {
		t.Fatal("read-only verifier created catalogue", e)
	}
	offer = sampleOffer("C100")
	offer.Package = fp["package"].(string)
	offer.Parameters["power"] = partValue{125, "mW"}
	store()
	binding.Manufacturer = "wrong identity"
	bindings[fp["id"].(string)] = binding
	writeJSON(sourcingPath(board), bindings)
	if r := verify(); r["matches"] != false || len(r["findings"].([]any)) != 1 {
		t.Fatal(r)
	}
	os.Remove(sourcingPath(board))
	if r := verify(); r["matches"] != false || len(r["unverified"].([]any)) != 1 {
		t.Fatal(r)
	}
	os.WriteFile(sourcingPath(board), []byte("not JSON"), 0600)
	run(5, intent, "verify", "--input", "-", "--db", db)
	run(4, intent, "verify", "--revision", "1", "--input", "-", "--db", db)
	for _, limits := range []any{nil, obj{}, obj{"power": obj{"min": 1}}, obj{"power": obj{"min": 1, "unit": "W", "typo": true}}, obj{"power": obj{"min": 2, "max": 1, "unit": "W"}}, obj{"power": obj{"min": 1, "max": nil, "unit": "W"}}} {
		bad := obj{"nets": nets, "ratings": obj{"R1": limits}}
		run(2, bad, "verify", "--input", "-", "--db", db)
	}
	after, _ := os.ReadFile(board)
	if !bytes.Equal(before, after) {
		t.Fatal("verification wrote board")
	}
	// Recheck the original successful read without any intervening catalogue write.
	os.Remove(db)
	offer = sampleOffer("C100")
	offer.Package = fp["package"].(string)
	offer.Parameters["power"] = partValue{125, "mW"}
	store()
	binding.Manufacturer = offer.Manufacturer
	bindings[fp["id"].(string)] = binding
	writeJSON(sourcingPath(board), bindings)
	catalogueBefore, _ := os.ReadFile(db)
	verify()
	catalogueAfter, _ := os.ReadFile(db)
	if !bytes.Equal(catalogueBefore, catalogueAfter) {
		t.Fatal("verification wrote catalogue")
	}
}
