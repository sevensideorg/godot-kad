package main

import (
	"context"
	"encoding/json"
	"math/rand"
	"path/filepath"
	"strconv"
	"testing"
)

func TestBOMGlobalOptimization(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	db := filepath.Join(dir, "catalog.db")
	input := filepath.Join(dir, "request.json")
	parts := []catalogPart{}
	for _, sku := range []string{"C1", "C2", "C3"} {
		p := sampleOffer(sku)
		p.Class = "extended"
		p.MOQ, p.OrderMultiple = 1, 1
		p.Prices = []priceBreak{{1, "0.02"}}
		parts = append(parts, p)
	}
	parts[0].Prices = []priceBreak{{1, "1"}, {10, "0.01"}}
	source := filepath.Join(dir, "parts.json")
	writeJSON(source, obj{"parts": parts})
	if r, e := importCatalog(ctx, db, source); e != nil || r["ok"] != true {
		t.Fatal(r, e)
	}
	group := func(id string, sku ...string) bomGroup {
		g := bomGroup{ID: id, Quantity: 5}
		for _, s := range sku {
			g.Candidates = append(g.Candidates, supplyBinding{Provider: "jlcpcb", SKU: s})
		}
		return g
	}
	req := bomRequest{Boards: 1, Currency: "USD", Service: "standard", Objective: "cost", Groups: []bomGroup{group("R1", "C1", "C2"), group("R2", "C1", "C3")}}
	run := func() obj {
		t.Helper()
		writeJSON(input, req)
		r, e := optimizeBOM(ctx, db, input)
		if e != nil || r["ok"] != true {
			t.Fatal(r, e)
		}
		return r["data"].(obj)
	}
	result := run()
	if result["feasible"] != true || result["optimal"] != true || result["costMicros"] != int64(100000) || result["extendedKinds"] != 1 {
		t.Fatal(result)
	}
	// Both objective functions must make the intended tradeoff.
	parts[0].Prices = []priceBreak{{1, "0.10"}}
	writeJSON(source, obj{"parts": parts})
	importCatalog(ctx, db, source)
	req.Objective = "extended"
	if r := run(); r["costMicros"] != int64(1000000) || r["extendedKinds"] != 1 {
		t.Fatal(r)
	}
	req.Objective = "cost"
	if r := run(); r["costMicros"] != int64(200000) || r["extendedKinds"] != 2 {
		t.Fatal(r)
	}
	parts[0].Prices = []priceBreak{{1, "1"}, {10, "0.01"}}
	// Independent line-by-line cost would miss the shared 10-piece price break.
	stock := 9
	parts[0].Stock = &stock
	writeJSON(source, obj{"parts": parts})
	importCatalog(ctx, db, source)
	result = run()
	if result["costMicros"] != int64(200000) || result["extendedKinds"] != 2 {
		t.Fatal(result)
	}
	max := 1
	req.MaxExtended = &max
	if r := run(); r["feasible"] != false || r["optimal"] != true {
		t.Fatal(r)
	}
	req.MaxExtended = nil
	req.MaxNodes = 1
	if r := run(); r["optimal"] != false || r["termination"] != "node-limit" {
		t.Fatal(r)
	}
	req.MaxNodes = 3
	if r := run(); r["optimal"] != false || r["feasible"] != true {
		t.Fatal("partial incumbent not retained", r)
	}
	req.MaxNodes = 0
	req.IncludeSetupFees = true
	if r := run(); r["feasible"] != false {
		t.Fatal("unknown setup fees accepted", r)
	}
}

// Compare the search with a separate full enumeration over small random BOMs.
func TestBOMAgainstEnumeration(t *testing.T) {
	rng := rand.New(rand.NewSource(42))
	dir := t.TempDir()
	db := filepath.Join(dir, "catalog.db")
	source := filepath.Join(dir, "parts.json")
	input := filepath.Join(dir, "request.json")
	for trial := 0; trial < 30; trial++ {
		parts := []catalogPart{}
		units := []int64{}
		stocks := []int{}
		for i := 0; i < 4; i++ {
			p := sampleOffer("C" + strconv.Itoa(i+1))
			p.Class = "extended"
			if i == 0 {
				p.Class = "basic"
			}
			unit := rng.Intn(10) + 1
			p.Prices = []priceBreak{{1, "0." + strconv.Itoa(unit) + "0000"}} // vary exact decimal prices
			cost, _ := money(p.Prices[0].UnitPrice)
			units = append(units, cost)
			p.MOQ, p.OrderMultiple = 1, 1
			stock := rng.Intn(12) + 1
			stocks = append(stocks, stock)
			p.Stock = &stock
			parts = append(parts, p)
		}
		writeJSON(source, obj{"parts": parts})
		r, e := importCatalog(context.Background(), db, source)
		if e != nil || r["ok"] != true {
			t.Fatal(r, e)
		}
		req := bomRequest{Boards: 1, Currency: "USD", Service: "standard", Objective: "extended"}
		alternatives := [][]int{}
		for i := 0; i < 4; i++ {
			g := bomGroup{ID: "R" + strconv.Itoa(i), Quantity: rng.Intn(4) + 1}
			var choices []int
			for j := 0; j < 4; j++ {
				if rng.Intn(2) == 0 {
					choices = append(choices, j)
					g.Candidates = append(g.Candidates, supplyBinding{Provider: "jlcpcb", SKU: parts[j].SKU})
				}
			}
			if len(choices) == 0 {
				choices = []int{0}
				g.Candidates = []supplyBinding{{Provider: "jlcpcb", SKU: parts[0].SKU}}
			}
			alternatives = append(alternatives, choices)
			req.Groups = append(req.Groups, g)
		}
		bestExt, bestCost := 100, int64(1<<62)
		demand := make([]int, 4)
		var enumerate func(int)
		enumerate = func(depth int) {
			if depth == 4 {
				ext, cost := 0, int64(0)
				for i, n := range demand {
					if n > stocks[i] {
						return
					}
					cost += int64(n) * units[i]
					if n > 0 && parts[i].Class == "extended" {
						ext++
					}
				}
				if ext < bestExt || ext == bestExt && cost < bestCost {
					bestExt, bestCost = ext, cost
				}
				return
			}
			for _, i := range alternatives[depth] {
				demand[i] += req.Groups[depth].Quantity
				enumerate(depth + 1)
				demand[i] -= req.Groups[depth].Quantity
			}
		}
		enumerate(0)
		writeJSON(input, req)
		r, e = optimizeBOM(context.Background(), db, input)
		if e != nil || r["ok"] != true {
			t.Fatal(r, e)
		}
		got := r["data"].(obj)
		if got["optimal"] != true {
			t.Fatal(got)
		}
		if bestExt == 100 {
			if got["feasible"] != false {
				t.Fatal(got)
			}
			continue
		}
		if got["costMicros"] != bestCost || got["extendedKinds"] != bestExt {
			b, _ := json.Marshal(req)
			t.Fatal(string(b), got, bestExt, bestCost)
		}
	}
}
