package main

import (
	"bytes"
	"encoding/csv"
	"fmt"
	"os"
	"sort"
	"strconv"
	"strings"
)

func validTable(kind string, raw []byte) bool {
	rows, err := csv.NewReader(bytes.NewReader(raw)).ReadAll()
	if err != nil || len(rows) == 0 {
		return false
	}
	header := "Ref,Val,Package,PosX,PosY,Rot,Side"
	if kind == "bom" {
		header = "References,Value,Footprint,Quantity"
	}
	if len(rows[0]) != strings.Count(header, ",")+1 || strings.Join(rows[0], ",") != header {
		return false
	}
	for _, row := range rows[1:] {
		if row[0] == "" {
			return false
		}
		if kind == "bom" {
			if n, err := strconv.Atoi(row[3]); err != nil || n < 1 {
				return false
			}
		} else {
			for _, n := range row[3:6] {
				if _, err := strconv.ParseFloat(n, 64); err != nil {
					return false
				}
			}
			if row[6] != "top" && row[6] != "bottom" {
				return false
			}
		}
	}
	return true
}

func writeBOM(path string, sheet obj) error {
	type part struct{ value, footprint string }
	groups := map[part][]string{}
	seen := map[string]string{}
	for _, raw := range sheet["symbols"].([]any) {
		fp := raw.(obj)
		if fp["dnp"] == true || fp["inBom"] == false {
			continue
		}
		ref := fp["ref"].(string)
		physical, _ := fp["footprint"].(string)
		if physical == "" {
			physical = fp["id"].(string)
		}
		if seen[ref] == physical {
			continue
		}
		if seen[ref] != "" || ref == "" || ref == "?" {
			return fmt.Errorf("missing or duplicate BOM reference %q", ref)
		}
		seen[ref] = physical
		key := part{fp["value"].(string), fp["package"].(string)}
		groups[key] = append(groups[key], ref)
	}
	var rows [][]string
	for key, refs := range groups {
		sort.Strings(refs)
		rows = append(rows, []string{strings.Join(refs, " "), key.value, key.footprint, strconv.Itoa(len(refs))})
	}
	sort.Slice(rows, func(i, j int) bool { return rows[i][0] < rows[j][0] })
	var buf bytes.Buffer
	writer := csv.NewWriter(&buf)
	if err := writer.Write([]string{"References", "Value", "Footprint", "Quantity"}); err != nil {
		return err
	}
	if err := writer.WriteAll(rows); err != nil {
		return err
	}
	return os.WriteFile(path, buf.Bytes(), 0600)
}
