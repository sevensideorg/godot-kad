package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"time"
)

type supplyBinding struct {
	Manufacturer string `json:"manufacturer,omitempty"`
	MPN          string `json:"mpn,omitempty"`
	Asset        string `json:"asset,omitempty"`

	Provider         string   `json:"provider"`
	SKU              string   `json:"sku"`
	Rotation         *float64 `json:"rotation,omitempty"`
	RotationEvidence string   `json:"rotationEvidence,omitempty"`
}
type supplyMap map[string]supplyBinding

func sourcingPath(board string) string {
	return board[:len(board)-len(filepath.Ext(board))] + ".sourcing.json"
}
func loadSourcing(board string) (supplyMap, string, error) {
	b, err := os.ReadFile(sourcingPath(board))
	if os.IsNotExist(err) {
		return supplyMap{}, "", nil
	}
	if err != nil {
		return nil, "", err
	}
	var m supplyMap
	if len(b) > 4<<20 {
		return nil, "", errors.New("sourcing map too large")
	}
	if err = json.Unmarshal(b, &m); err != nil || m == nil {
		return nil, "", errors.New("invalid sourcing map")
	}
	return m, fmt.Sprintf("%x", sha256.Sum256(b)), nil
}
func writeJSON(path string, data any) error {
	b, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(path, append(b, '\n'), 0600)
}
func findSupply(ctx context.Context, path string, b supplyBinding) (catalogPart, error) {
	rows, err := catalogItems(ctx, path, "", b.Provider, b.SKU, 2, 0)
	if err != nil {
		return catalogPart{}, err
	}
	if len(rows) != 1 {
		return catalogPart{}, errors.New("catalog item missing")
	}
	return rows[0], nil
}
func supplySnapshot(ctx context.Context, board string, revision any) (obj, error) {
	resolved, err := boardForProject(board)
	if err != nil {
		return nil, err
	}
	if resolved == "" {
		return nil, errors.New("--board required")
	}
	absolute, err := filepath.Abs(resolved)
	if err != nil {
		return nil, err
	}
	reply, err := readRevision(ctx, absolute, obj{"command": "inspect"}, revision)
	if reply != nil && reply["ok"] == true {
		reply["board"] = absolute
	}
	return reply, err
}
func supplyPlan(ctx context.Context, board, db, input string, revision any, apply bool) (obj, error) {
	r, err := supplySnapshot(ctx, board, revision)
	if err != nil || r["ok"] != true {
		return r, err
	}
	board = r["board"].(string)
	data := r["data"].(obj)
	current, digest, err := loadSourcing(board)
	if err != nil {
		return nil, err
	}
	in, err := inputFile(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	var m supplyMap
	raw, _ := json.Marshal(in["bindings"])
	if err = json.Unmarshal(raw, &m); err != nil || m == nil {
		return failure(2, "expected UUID-keyed bindings"), nil
	}
	parts := map[string]obj{}
	for _, v := range data["footprints"].([]any) {
		p := v.(obj)
		parts[p["id"].(string)] = p
	}
	for id, b := range m {
		p := parts[id]
		if p == nil {
			return failure(2, "unknown component UUID"), nil
		}
		if b.Provider == "" || b.SKU == "" {
			return failure(2, "provider and sku required"), nil
		}
		item, e := findSupply(ctx, db, b)
		if e != nil {
			return failure(5, e.Error()), nil
		}
		if item.Rights.CommercialUse != "allowed" {
			return failure(5, "commercial use unconfirmed: "+b.SKU), nil
		}
		if item.Package != p["package"] {
			return failure(5, "footprint differs for "+p["ref"].(string)), nil
		}
		for key, value := range map[string]string{"manufacturer": item.Manufacturer, "mpn": item.MPN} {
			if actual, _ := p[key].(string); actual != "" && actual != value {
				return failure(5, "identity differs for "+p["ref"].(string)), nil
			}
		}
		b.Manufacturer, b.MPN, b.Asset = item.Manufacturer, item.MPN, item.Asset
		m[id] = b
		if b.Rotation != nil && (math.IsNaN(*b.Rotation) || math.IsInf(*b.Rotation, 0) || math.Abs(*b.Rotation) > 360 || b.RotationEvidence == "") {
			return failure(2, "rotation needs finite degrees and evidence"), nil
		}
	}
	proposal := obj{"boardId": data["boardId"], "baseRevision": r["revision"], "beforeDigest": digest, "bindings": m, "before": current}
	if !apply {
		r["data"] = proposal
		delete(r, "board")
		return r, nil
	}
	if in["boardId"] != data["boardId"] || fmt.Sprint(in["baseRevision"]) != fmt.Sprint(r["revision"]) || in["beforeDigest"] != digest {
		return failure(4, "sourcing or board changed; plan again"), nil
	}
	// Serialize writers with an exclusive lock, then repeat both conflict checks.
	lock, err := os.OpenFile(sourcingPath(board)+".lock", os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return failure(4, "sourcing writer active"), nil
	}
	lock.Close()
	defer os.Remove(lock.Name())
	_, check, err := loadSourcing(board)
	if err != nil {
		return nil, err
	}
	if check != digest {
		return failure(4, "sourcing changed"), nil
	}
	if latest, e := checkRevision(ctx, board, r); e != nil || latest != nil {
		return latest, e
	}
	tmp, err := os.CreateTemp(filepath.Dir(board), ".sourcing-")
	if err != nil {
		return nil, err
	}
	tmp.Close()
	defer os.Remove(tmp.Name())
	if err = writeJSON(tmp.Name(), m); err != nil {
		return nil, err
	}
	if err = os.Rename(tmp.Name(), sourcingPath(board)); err != nil {
		return nil, err
	}
	r["data"] = obj{"path": sourcingPath(board), "bindings": m, "previous": current}
	delete(r, "board")
	return r, nil
}
func offerCost(p catalogPart, quantity int) (int, int64, bool) {
	if quantity < 1 || quantity > 1000000000 {
		return 0, 0, false
	}
	n := quantity
	if p.MOQ > n {
		n = p.MOQ
	}
	multiple := p.OrderMultiple
	if multiple < 1 {
		multiple = 1
	}
	n = (n + multiple - 1) / multiple * multiple
	price := int64(-1)
	for _, tier := range p.Prices {
		if tier.Quantity <= n {
			price, _ = money(tier.UnitPrice)
		}
	}
	if price < 0 || int64(n) > math.MaxInt64/max64(1, price) {
		return n, 0, false
	}
	return n, price * int64(n), true
}
func max64(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}
func sourcingCheck(ctx context.Context, board, db string, revision any, boards, spares int, service string) (obj, error) {
	if boards < 1 || boards > 100000 || spares < 0 || spares > 100000 {
		return failure(2, "invalid boards or spares"), nil
	}
	r, err := supplySnapshot(ctx, board, revision)
	if err != nil || r["ok"] != true {
		return r, err
	}
	board = r["board"].(string)
	bindings, _, err := loadSourcing(board)
	if err != nil {
		return nil, err
	}
	lines := []obj{}
	counts := map[string]int{}
	items := map[string]catalogPart{}
	problems := []string{}
	for _, v := range r["data"].(obj)["footprints"].([]any) {
		fp := v.(obj)
		if fp["dnp"] == true || fp["inBom"] == false {
			continue
		}
		id := fp["id"].(string)
		binding, ok := bindings[id]
		line := obj{"id": id, "ref": fp["ref"], "issues": []string{}}
		issue := func(s string) {
			line["issues"] = append(line["issues"].([]string), s)
			problems = append(problems, fp["ref"].(string)+": "+s)
		}
		if !ok {
			issue("no supplier selection")
		} else {
			item, e := findSupply(ctx, db, binding)
			if e != nil {
				issue(e.Error())
			} else {
				key := item.Provider + "/" + item.SKU
				counts[key]++
				items[key] = item
				line["provider"], line["sku"] = item.Provider, item.SKU
				line["fetchedAt"], line["validUntil"] = item.FetchedAt, item.ValidUntil
				expiry, _ := time.Parse(time.RFC3339, item.ValidUntil)
				if !time.Now().Before(expiry) {
					issue("offer expired")
				}
				if item.Provider != "jlcpcb" || item.Assembly == nil {
					issue("JLCPCB assembly unconfirmed")
				} else if !*item.Assembly {
					issue("not assembly eligible")
				}
				if item.Service != service {
					issue("assembly service differs")
				}
				if item.Rights.CommercialUse != "allowed" {
					issue("commercial use unconfirmed")
				}
				if item.Package != fp["package"] {
					issue("footprint differs")
				}
				if binding.Rotation == nil || binding.RotationEvidence == "" {
					issue("placement rotation unverified")
				}
			}
		}
		lines = append(lines, line)
	}
	offers := []obj{}
	subtotal := map[string]int64{}
	setup := map[string]int64{}
	unknownFees := false
	keys := []string{}
	for k := range counts {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, key := range keys {
		p := items[key]
		need := boards*counts[key] + spares
		n, cost, known := offerCost(p, need)
		offer := obj{"provider": p.Provider, "sku": p.SKU, "required": need, "orderQuantity": n, "class": p.Class, "currency": p.Currency, "stock": p.Stock, "costKnown": known}
		if p.Stock == nil || *p.Stock < n {
			problems = append(problems, key+": stock unknown or insufficient")
		}
		if known {
			if cost > math.MaxInt64-subtotal[p.Currency] {
				return failure(5, "cost exceeds supported range"), nil
			}
			subtotal[p.Currency] += cost
			offer["costMicros"] = cost
		} else {
			problems = append(problems, key+": price unknown")
		}
		if p.SetupFee != nil {
			fee, _ := money(*p.SetupFee)
			if fee > math.MaxInt64-setup[p.Currency] {
				return failure(5, "setup cost exceeds supported range"), nil
			}
			setup[p.Currency] += fee
		} else {
			unknownFees = true
		}
		offers = append(offers, offer)
	}
	r["data"] = obj{"ready": len(problems) == 0, "items": lines, "offers": offers, "issues": problems, "subtotalMicros": subtotal, "setupFeeMicros": setup, "otherFeesUnknown": true, "setupFeesUnknown": unknownFees, "service": service}
	delete(r, "board")
	return r, nil
}
