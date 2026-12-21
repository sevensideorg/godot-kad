package main

import (
	"context"
	"encoding/json"
	"math"
	"sort"
	"time"
)

type bomGroup struct {
	ID          string                    `json:"id"`
	Quantity    int                       `json:"quantity"`
	Package     string                    `json:"package"`
	Constraints map[string]partConstraint `json:"constraints,omitempty"`
	Candidates  []supplyBinding           `json:"candidates"`
}
type bomRequest struct {
	Boards           int        `json:"boards"`
	Spares           int        `json:"spares"`
	Currency         string     `json:"currency"`
	Service          string     `json:"service"`
	Objective        string     `json:"objective"`
	IncludeSetupFees bool       `json:"includeSetupFees"`
	MaxExtended      *int       `json:"maxExtended,omitempty"`
	Budget           *string    `json:"budget,omitempty"`
	MaxNodes         int        `json:"maxNodes,omitempty"`
	Groups           []bomGroup `json:"groups"`
}
type bomChoice struct {
	binding supplyBinding
	index   int
}
type bomItem struct {
	part   catalogPart
	demand int
}
type bomScore struct {
	extended int
	cost     int64
}

func (a bomScore) better(b bomScore, objective string) bool {
	if objective == "extended" && a.extended != b.extended {
		return a.extended < b.extended
	}
	if a.cost != b.cost {
		return a.cost < b.cost
	}
	return a.extended < b.extended
}
func optimizeBOM(ctx context.Context, path, input string) (obj, error) {
	raw, err := inputFile(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	b, err := json.Marshal(raw)
	if err != nil {
		return nil, err
	}
	var req bomRequest
	if err = json.Unmarshal(b, &req); err != nil {
		return failure(2, err.Error()), nil
	}
	if req.Objective == "" {
		req.Objective = "extended"
	}
	if req.MaxNodes == 0 {
		req.MaxNodes = 1000000
	}
	if req.Boards < 1 || req.Boards > 100000 || req.Spares < 0 || req.Spares > 100000 || len(req.Currency) != 3 || req.Service == "" || len(req.Groups) == 0 || len(req.Groups) > 256 || req.MaxNodes < 1 || req.MaxNodes > 10000000 || req.MaxExtended != nil && *req.MaxExtended < 0 || req.Objective != "cost" && req.Objective != "extended" {
		return failure(2, "expected boards, currency, service, 1–256 groups and valid objective/limits"), nil
	}
	var budget int64 = math.MaxInt64
	if req.Budget != nil {
		budget, err = money(*req.Budget)
		if err != nil {
			return failure(2, err.Error()), nil
		}
	}
	// A single SELECT fixes the catalog observation for the entire optimization.
	db, err := openCatalog(ctx, path)
	if err != nil {
		return nil, err
	}
	defer db.Close()
	rows, err := db.QueryContext(ctx, "SELECT payload FROM parts ORDER BY provider,sku")
	if err != nil {
		return nil, err
	}
	offers := map[string]catalogPart{}
	for rows.Next() {
		var text string
		if err = rows.Scan(&text); err != nil {
			rows.Close()
			return nil, err
		}
		var p catalogPart
		if err = json.Unmarshal([]byte(text), &p); err != nil {
			rows.Close()
			return nil, err
		}
		offers[p.Provider+"/"+p.SKU] = p
	}
	err = rows.Err()
	rows.Close()
	if err != nil {
		return nil, err
	}
	items := []bomItem{}
	index := map[string]int{}
	choices := make([][]bomChoice, len(req.Groups))
	ids := map[string]bool{}
	rejections := []obj{}
	now := time.Now()
	for i, g := range req.Groups {
		if g.ID == "" || ids[g.ID] || g.Quantity < 1 || g.Quantity > 100000 || len(g.Candidates) == 0 || len(g.Candidates) > 256 {
			return failure(2, "groups require unique IDs, positive quantities and explicit candidates"), nil
		}
		ids[g.ID] = true
		if err = validateConstraints(g.Constraints); err != nil {
			return failure(2, err.Error()), nil
		}
		seen := map[string]bool{}
		for _, c := range g.Candidates {
			key := c.Provider + "/" + c.SKU
			if seen[key] {
				return failure(2, "duplicate candidate "+key), nil
			}
			seen[key] = true
			p, exists := offers[key]
			reason := ""
			expiry, _ := time.Parse(time.RFC3339, p.ValidUntil)
			switch {
			case !exists:
				reason = "catalog item missing"
			case p.Provider != "jlcpcb" || p.Assembly == nil || !*p.Assembly || p.Service != req.Service:
				reason = "assembly eligibility"
			case p.Rights.CommercialUse != "allowed":
				reason = "commercial permission"
			case !now.Before(expiry):
				reason = "expired"
			case p.Currency != req.Currency:
				reason = "currency mismatch"
			case p.Class != "basic" && p.Class != "extended" && p.Class != "promotional":
				reason = "unknown assembly class"
			case p.Stock == nil:
				reason = "unknown stock"
			case g.Package != "" && p.Package != g.Package:
				reason = "package mismatch"
			case !matchesConstraints(p, g.Constraints):
				reason = "electrical constraints"
			case req.IncludeSetupFees && p.SetupFee == nil:
				reason = "unknown setup fee"
			}
			if reason != "" {
				rejections = append(rejections, obj{"id": g.ID, "sku": key, "reason": reason})
				continue
			}
			at, ok := index[key]
			if !ok {
				at = len(items)
				index[key] = at
				items = append(items, bomItem{part: p})
			}
			choices[i] = append(choices[i], bomChoice{c, at})
		}
		sort.Slice(choices[i], func(a, b int) bool { return choices[i][a].index < choices[i][b].index })
	}
	order := make([]int, len(req.Groups))
	for i := range order {
		order[i] = i
	}
	sort.SliceStable(order, func(i, j int) bool { return len(choices[order[i]]) < len(choices[order[j]]) })
	current := make([]bomChoice, len(order))
	best := []bomChoice(nil)
	bestScore := bomScore{math.MaxInt, math.MaxInt64}
	nodes := 0
	termination := "exhausted"
	var search func(int, int)
	search = func(depth, extended int) {
		if termination != "exhausted" {
			return
		}
		if ctx.Err() != nil {
			termination = "timeout"
			return
		}
		if nodes >= req.MaxNodes {
			termination = "node-limit"
			return
		}
		nodes++
		if req.MaxExtended != nil && extended > *req.MaxExtended || req.Objective == "extended" && best != nil && extended > bestScore.extended {
			return
		}
		if depth == len(order) {
			score := bomScore{extended: extended}
			for _, v := range items {
				if v.demand == 0 {
					continue
				}
				n, cost, known := offerCost(v.part, v.demand+req.Spares)
				if !known || n > *v.part.Stock {
					return
				}
				if req.IncludeSetupFees {
					fee, _ := money(*v.part.SetupFee)
					if cost > math.MaxInt64-fee {
						return
					}
					cost += fee
				}
				if cost > budget-score.cost {
					return
				}
				score.cost += cost
			}
			if best == nil || score.better(bestScore, req.Objective) {
				best = append([]bomChoice{}, current...)
				bestScore = score
			}
			return
		}
		group := order[depth]
		quantity := req.Groups[group].Quantity * req.Boards
		for _, choice := range choices[group] {
			item := &items[choice.index]
			first := item.demand == 0
			item.demand += quantity
			ext := extended
			if first && item.part.Class == "extended" {
				ext++
			}
			// Quantity only grows. Cost may fall at a price break, so never prune on partial cost.
			n, _, _ := offerCost(item.part, item.demand+req.Spares)
			if n > 0 && n <= *item.part.Stock {
				current[group] = choice
				search(depth+1, ext)
			}
			item.demand -= quantity
			if termination != "exhausted" {
				return
			}
		}
	}
	search(0, 0)
	data := obj{"feasible": best != nil, "optimal": termination == "exhausted", "termination": termination, "nodes": nodes, "objective": req.Objective, "currency": req.Currency, "includeSetupFees": req.IncludeSetupFees, "rejections": rejections, "pinCompatibility": "requires review", "otherFeesUnknown": true, "orderPolicy": "minimum-required-rounded-to-MOQ-and-order-multiple"}
	if best != nil {
		bindings := supplyMap{}
		allocations := []obj{}
		for i, c := range best {
			g := req.Groups[i]
			bindings[g.ID] = c.binding
			items[c.index].demand += g.Quantity * req.Boards
		}
		feesUnknown := false
		for _, v := range items {
			if v.demand == 0 {
				continue
			}
			n, cost, _ := offerCost(v.part, v.demand+req.Spares)
			allocations = append(allocations, obj{"provider": v.part.Provider, "sku": v.part.SKU, "required": v.demand + req.Spares, "orderQuantity": n, "partsCostMicros": cost, "class": v.part.Class, "fetchedAt": v.part.FetchedAt, "validUntil": v.part.ValidUntil})
			feesUnknown = feesUnknown || v.part.SetupFee == nil
		}
		data["bindings"], data["offers"], data["costMicros"], data["extendedKinds"] = bindings, allocations, bestScore.cost, bestScore.extended
		data["setupFeesUnknown"] = feesUnknown
		data["costScope"] = "parts"
		if req.IncludeSetupFees {
			data["costScope"] = "parts-and-setup"
		}
	}
	return success(data), nil
}
