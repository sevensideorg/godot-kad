package main

import (
	"context"
	"crypto/sha256"
	"encoding/csv"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

func writeCSV(path string, rows [][]string) error {
	f, err := os.OpenFile(path, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	w := csv.NewWriter(f)
	w.WriteAll(rows)
	e := w.Error()
	closeErr := f.Close()
	if e != nil {
		return e
	}
	return closeErr
}
func runJLCExport(ctx context.Context, board string, req obj, db string, boards, spares int, service string) (obj, error) {
	check, err := sourcingCheck(ctx, board, db, req["revision"], boards, spares, service)
	if err != nil || check["ok"] != true {
		return check, err
	}
	if check["data"].(obj)["ready"] != true {
		return obj{"apiVersion": "1", "ok": false, "revision": check["revision"], "data": check["data"], "errors": []obj{{"code": 5, "message": "resolve sourcing issues before JLCPCB export"}}}, nil
	}
	snap, err := supplySnapshot(ctx, board, check["revision"])
	if err != nil || snap["ok"] != true {
		return snap, err
	}
	board = snap["board"].(string)
	mapping, digest, err := loadSourcing(board)
	if err != nil {
		return nil, err
	}
	dest, err := filepath.Abs(req["output"].(string))
	if err != nil {
		return nil, err
	}
	if _, e := os.Lstat(dest); !os.IsNotExist(e) {
		return failure(4, "output must be a new directory"), nil
	}
	tmp, err := os.MkdirTemp(filepath.Dir(dest), ".jlc-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	bundle := filepath.Join(tmp, "fabrication")
	result, err := runExport(ctx, board, obj{"format": "gerber,drill,bom,pos", "output": bundle, "revision": check["revision"], "drc": true})
	if err != nil || result["ok"] != true {
		return result, err
	}
	manifest := result["data"].(obj)
	if manifest["stale"] == true {
		return failure(4, "board changed during export"), nil
	}
	data := snap["data"].(obj)
	parts := map[string]obj{}
	expected := map[string]bool{}
	type key struct{ SKU, Value, Package string }
	groups := map[key][]string{}
	for _, raw := range data["footprints"].([]any) {
		fp := raw.(obj)
		if fp["dnp"] == true || fp["inBom"] == false {
			continue
		}
		ref := fp["ref"].(string)
		if expected[ref] || ref == "" || ref == "?" {
			return failure(5, "duplicate or missing reference"), nil
		}
		b := mapping[fp["id"].(string)]
		if !strings.HasPrefix(b.SKU, "C") {
			return failure(5, "JLCPCB requires C-number SKUs"), nil
		}
		if _, e := strconv.ParseUint(strings.TrimPrefix(b.SKU, "C"), 10, 64); e != nil {
			return failure(5, "invalid C-number"), nil
		}
		groups[key{b.SKU, fp["value"].(string), fp["package"].(string)}] = append(groups[key{b.SKU, fp["value"].(string), fp["package"].(string)}], ref)
		parts[ref], expected[ref] = fp, true
	}
	rows := [][]string{{"Comment", "Designator", "Footprint", "LCSC Part #"}}
	keys := []key{}
	for k := range groups {
		keys = append(keys, k)
	}
	sort.Slice(keys, func(i, j int) bool {
		return keys[i].SKU+keys[i].Value+keys[i].Package < keys[j].SKU+keys[j].Value+keys[j].Package
	})
	for _, k := range keys {
		refs := groups[k]
		sort.Strings(refs)
		rows = append(rows, []string{k.Value, strings.Join(refs, ","), k.Package, k.SKU})
	}
	if err = writeCSV(filepath.Join(bundle, "jlcpcb-bom.csv"), rows); err != nil {
		return nil, err
	}
	base := strings.TrimSuffix(filepath.Base(board), filepath.Ext(board))
	file, err := os.Open(filepath.Join(bundle, base+"-pos.csv"))
	if err != nil {
		return nil, err
	}
	pos, err := csv.NewReader(file).ReadAll()
	file.Close()
	if err != nil || len(pos) == 0 || strings.Join(pos[0], ",") != "Ref,Val,Package,PosX,PosY,Rot,Side" {
		return failure(5, "unexpected KiCad placement format"), nil
	}
	cpl := [][]string{{"Designator", "Mid X", "Mid Y", "Rotation", "Layer"}}
	for _, row := range pos[1:] {
		if len(row) != 7 {
			return failure(5, "invalid placement row"), nil
		}
		ref := row[0]
		fp := parts[ref]
		if fp == nil {
			continue
		}
		if !expected[ref] {
			return failure(5, "duplicate CPL reference"), nil
		}
		expected[ref] = false
		rotation, e := strconv.ParseFloat(row[5], 64)
		if e != nil || math.IsNaN(rotation) || math.IsInf(rotation, 0) {
			return failure(5, "invalid placement angle"), nil
		}
		b := mapping[fp["id"].(string)]
		rotation = math.Mod(rotation+*b.Rotation+360, 360)
		if row[6] != "top" && row[6] != "bottom" {
			return failure(5, "unknown board side"), nil
		}
		cpl = append(cpl, []string{ref, row[3], row[4], strconv.FormatFloat(rotation, 'f', 6, 64), row[6]})
	}
	for _, missing := range expected {
		if missing {
			return failure(5, "BOM/CPL component sets differ"), nil
		}
	}
	sort.Slice(cpl[1:], func(i, j int) bool { return cpl[i+1][0] < cpl[j+1][0] })
	if err = writeCSV(filepath.Join(bundle, "jlcpcb-cpl.csv"), cpl); err != nil {
		return nil, err
	}
	latest, err := sourcingCheck(ctx, board, db, check["revision"], boards, spares, service)
	if err != nil || latest["ok"] != true {
		return latest, err
	}
	a, _ := json.Marshal(check["data"])
	b, _ := json.Marshal(latest["data"])
	_, nowDigest, err := loadSourcing(board)
	if err != nil {
		return nil, err
	}
	if string(a) != string(b) || digest != nowDigest {
		return failure(4, "supplier selection or offers changed during export"), nil
	}
	manifest["profile"], manifest["sourcing"], manifest["sourcingDigest"] = "jlcpcb", check["data"], digest
	manifest["placementConvention"] = "KiCad 9 mm positions, explicit per-component rotation correction; assembly preview still required"
	for _, name := range []string{"jlcpcb-bom.csv", "jlcpcb-cpl.csv"} {
		raw, e := os.ReadFile(filepath.Join(bundle, name))
		if e != nil {
			return nil, e
		}
		manifest["files"] = append(manifest["files"].([]obj), obj{"name": name, "kind": "jlcpcb", "bytes": len(raw), "sha256": fmt.Sprintf("%x", sha256.Sum256(raw))})
	}
	if err = writeJSON(filepath.Join(bundle, "manifest.json"), manifest); err != nil {
		return nil, err
	}
	if err = ctx.Err(); err != nil {
		return nil, err
	}
	if err = publishDir(bundle, dest); err != nil {
		return nil, err
	}
	manifest["output"] = dest
	result["data"] = manifest
	return result, nil
}
