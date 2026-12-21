package main

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"maps"
	"net/url"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// Each listed net is a complete set of terminals. Unlisted nets are out of scope.
// Keep intent independent of ERC: two passive pins can swap without an ERC error.
func checkIntent(result, intent obj) obj {
	sheet := result["data"].(obj)
	nets, _ := intent["nets"].(obj)
	values, _ := intent["values"].(obj)
	if len(nets) == 0 {
		return failure(2, "expected nonempty nets and optional values, unused and ratings")
	}
	for key, value := range intent {
		if key != "nets" && key != "values" && key != "unused" && key != "ratings" {
			return failure(2, "unknown intent field: "+key)
		}
		if key == "values" || key == "ratings" {
			if _, ok := value.(obj); !ok {
				return failure(2, "expected "+key+" object")
			}
		}
	}
	actual := map[string][]string{}
	parts := map[string]string{}
	identities := map[string]string{}
	terminals := map[string]string{}
	for _, raw := range sheet["symbols"].([]any) {
		s := raw.(obj)
		ref := s["ref"].(string)
		id, _ := s["footprint"].(string)
		if id == "" {
			id, _ = s["id"].(string)
		}
		if value, exists := parts[ref]; exists && (id == "" || identities[ref] != id || value != s["value"]) {
			return failure(5, "ambiguous reference: "+ref)
		}
		parts[ref] = s["value"].(string)
		identities[ref] = id
		for _, raw := range s["pins"].([]any) {
			pin := raw.(obj)
			key := ref + "." + pin["number"].(string)
			name := ""
			if pin["net"] != "" {
				name = pin["name"].(string)
			}
			if old, exists := terminals[key]; exists {
				if old != name {
					return failure(5, "conflicting unit pin: "+key)
				}
				continue
			}
			terminals[key] = name
			if name != "" {
				actual[name] = append(actual[name], key)
			}
		}
	}
	findings := []obj{}
	seen := map[string]bool{}
	for _, name := range slices.Sorted(maps.Keys(nets)) {
		pins, _ := nets[name].([]any)
		if strings.TrimSpace(name) == "" || len(pins) == 0 {
			return failure(2, "each net needs a name and at least one terminal")
		}
		want := make([]string, len(pins))
		for i, p := range pins {
			key, _ := p.(string)
			ref, number, _ := strings.Cut(key, ".")
			if ref == "" || number == "" || seen[key] {
				return failure(2, "expected unique Ref.Pin terminals: "+key)
			}
			seen[key] = true
			want[i] = key
		}
		slices.Sort(want)
		got := actual[name]
		slices.Sort(got)
		if !slices.Equal(want, got) {
			findings = append(findings, obj{"net": name, "expected": want, "actual": append([]string{}, got...)})
		}
	}
	for _, ref := range slices.Sorted(maps.Keys(values)) {
		want, ok := values[ref].(string)
		if !ok || want == "" || ref == "" {
			return failure(2, "expected nonempty component references and values")
		}
		if parts[ref] != want {
			findings = append(findings, obj{"ref": ref, "expected": want, "actual": parts[ref]})
		}
	}
	unused := []any{}
	if raw, exists := intent["unused"]; exists {
		var ok bool
		unused, ok = raw.([]any)
		if !ok {
			return failure(2, "expected unused terminal array")
		}
	}
	for _, raw := range unused {
		key, ok := raw.(string)
		ref, pin, valid := strings.Cut(key, ".")
		if !ok || !valid || ref == "" || pin == "" || seen[key] {
			return failure(2, "expected unique unused Ref.Pin: "+key)
		}
		seen[key] = true
		actual, exists := terminals[key]
		if !exists || actual != "" {
			findings = append(findings, obj{"terminal": key, "expected": "unused", "actual": actual, "exists": exists})
		}
	}
	result["data"] = obj{"matches": len(findings) == 0, "findings": findings, "netsChecked": len(nets), "valuesChecked": len(values), "unusedChecked": len(unused), "ercFindings": sheet["findings"]}
	return result
}

// Ratings come from the bound catalogue, never from the model's final answer.
// Missing, stale or unbound evidence remains unverified rather than passing.
func verifyBoard(ctx context.Context, board string, revision any, intent obj, db string) (obj, error) {
	rawRatings, hasRatings := intent["ratings"]
	if !hasRatings {
		r, e := readRevision(ctx, board, obj{"command": "schematic"}, revision)
		if e == nil && r["ok"] == true {
			r = checkIntent(r, intent)
		}
		return r, e
	}
	var ratings map[string]map[string]partConstraint
	raw, _ := json.Marshal(rawRatings)
	decoder := json.NewDecoder(bytes.NewReader(raw))
	decoder.DisallowUnknownFields()
	if decoder.Decode(&ratings) != nil || len(ratings) == 0 {
		return failure(2, "ratings needs reference-keyed parameter constraints"), nil
	}
	references, _ := rawRatings.(obj)
	for ref, limits := range ratings {
		if ref == "" || len(limits) == 0 {
			return failure(2, "empty rating reference or parameters"), nil
		}
		parameters, _ := references[ref].(obj)
		for key := range limits {
			if key == "" {
				return failure(2, "empty rating parameter"), nil
			}
			constraint, _ := parameters[key].(obj)
			for _, bound := range []string{"min", "max"} {
				if value, exists := constraint[bound]; exists && value == nil {
					return failure(2, "rating bounds must be numbers; omit an unused bound"), nil
				}
			}
		}
		if e := validateConstraints(limits); e != nil {
			return failure(2, e.Error()), nil
		}
	}
	snap, e := supplySnapshot(ctx, board, revision)
	if e != nil || snap["ok"] != true {
		return snap, e
	}
	board = snap["board"].(string)
	data := snap["data"].(obj)
	r := checkIntent(obj{"apiVersion": "1", "ok": true, "revision": snap["revision"], "errors": []obj{}, "data": data["circuit"]}, intent)
	if r["ok"] != true {
		return r, nil
	}
	out := r["data"].(obj)
	unverified := []obj{}
	checked := []obj{}
	findings := out["findings"].([]obj)
	parts := map[string]obj{}
	for _, raw := range data["footprints"].([]any) {
		p := raw.(obj)
		parts[p["ref"].(string)] = p
	}
	bindings, digest, bindingErr := loadSourcing(board)
	if bindingErr != nil {
		return failure(5, bindingErr.Error()), nil
	}
	// A read transaction pins all parameter evidence to one catalogue snapshot.
	// mode=ro also prevents verification from creating an absent catalogue.
	absolute, e := filepath.Abs(db)
	if e != nil {
		return nil, e
	}
	catalogue, e := sql.Open("sqlite", readOnlyCatalogURI(absolute))
	if e != nil {
		return nil, e
	}
	defer catalogue.Close()
	tx, catalogueErr := catalogue.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if tx != nil {
		defer tx.Rollback()
	}
	for _, ref := range slices.Sorted(maps.Keys(ratings)) {
		fp := parts[ref]
		b, ok := bindings[stringValue(fp, "id")]
		if fp == nil || !ok || b.Provider == "" || b.SKU == "" {
			unverified = append(unverified, obj{"ref": ref, "reason": "missing component or sourcing binding"})
			continue
		}
		item := catalogPart{}
		var payload string
		err := catalogueErr
		if err == nil {
			err = tx.QueryRowContext(ctx, "SELECT payload FROM parts WHERE provider=? AND sku=?", b.Provider, b.SKU).Scan(&payload)
		}
		if err == nil {
			err = json.Unmarshal([]byte(payload), &item)
		}
		if err == nil {
			err = validatePart(item)
		}
		expiry, stampErr := time.Parse(time.RFC3339, item.ValidUntil)
		if err != nil || stampErr != nil || !expiry.After(time.Now()) {
			unverified = append(unverified, obj{"ref": ref, "reason": "missing or expired catalogue record"})
			continue
		}
		if b.Provider != item.Provider || b.SKU != item.SKU || b.Manufacturer != item.Manufacturer || b.MPN != item.MPN || item.Package != fp["package"] || stringValue(fp, "manufacturer") != "" && fp["manufacturer"] != item.Manufacturer || stringValue(fp, "mpn") != "" && fp["mpn"] != item.MPN {
			findings = append(findings, obj{"ref": ref, "type": "rating_identity", "reason": "bound identity or package differs"})
			continue
		}
		for _, key := range slices.Sorted(maps.Keys(ratings[ref])) {
			limit := ratings[ref][key]
			value, exists := item.Parameters[key]
			_, unit, err := unitValue(value)
			_, want, _ := unitValue(partValue{Unit: limit.Unit})
			if !exists || err != nil || unit != want {
				unverified = append(unverified, obj{"ref": ref, "parameter": key, "reason": "missing or incompatible rating evidence"})
				continue
			}
			row := obj{"ref": ref, "parameter": key, "actual": value, "required": limit, "source": item.Source, "provider": item.Provider, "sku": item.SKU, "manufacturer": item.Manufacturer, "mpn": item.MPN, "fetchedAt": item.FetchedAt, "validUntil": item.ValidUntil}
			checked = append(checked, row)
			if !matchesConstraints(item, map[string]partConstraint{key: limit}) {
				row["type"] = "rating"
				findings = append(findings, row)
			}
		}
	}
	_, after, err := loadSourcing(board)
	if err != nil || after != digest {
		return failure(4, "sourcing changed during verification"), nil
	}
	if stale, err := checkRevision(ctx, board, snap); err != nil || stale != nil {
		return stale, err
	}
	out["findings"], out["ratingEvidence"], out["unverified"] = findings, checked, unverified
	out["matches"] = len(findings) == 0 && len(unverified) == 0
	out["fullDrc"] = false
	out["scope"] = "listed intent and catalogue parameters; not thermal, signal-integrity or manufacturing approval"
	return r, nil
}
func stringValue(data obj, key string) string { value, _ := data[key].(string); return value }

func readOnlyCatalogURI(absolute string) string {
	path := filepath.ToSlash(absolute)
	if !strings.HasPrefix(path, "/") {
		path = "/" + path // A drive letter is a path, not a URI authority.
	}
	return (&url.URL{Scheme: "file", Path: path, RawQuery: "mode=ro"}).String()
}
