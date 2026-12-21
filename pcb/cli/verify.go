package main

import (
	"maps"
	"slices"
	"strings"
)

// Each listed net is a complete set of terminals. Unlisted nets are out of scope.
// Keep intent independent of ERC: two passive pins can swap without an ERC error.
func checkIntent(result, intent obj) obj {
	sheet := result["data"].(obj)
	nets, _ := intent["nets"].(obj)
	values, ok := intent["values"].(obj)
	if len(nets) == 0 || len(intent) > 2 || !ok && len(intent) > 1 {
		return failure(2, "expected nets and optional values, e.g. {\"nets\":{\"GND\":[\"D1.1\",\"J1.1\"]}}")
	}
	actual := map[string][]string{}
	parts := map[string]string{}
	for _, raw := range sheet["symbols"].([]any) {
		s := raw.(obj)
		ref := s["ref"].(string)
		if _, exists := parts[ref]; exists {
			return failure(5, "ambiguous reference: "+ref)
		}
		parts[ref] = s["value"].(string)
		for _, p := range s["pins"].([]any) {
			pin := p.(obj)
			if pin["net"] != "" {
				name := pin["name"].(string)
				actual[name] = append(actual[name], ref+"."+pin["number"].(string))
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
	result["data"] = obj{"matches": len(findings) == 0, "findings": findings, "netsChecked": len(nets), "valuesChecked": len(values), "ercFindings": sheet["findings"]}
	return result
}
