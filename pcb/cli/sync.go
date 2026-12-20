package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/xml"
	"fmt"
	"maps"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

type sheetPart struct {
	Ref      string `xml:"ref,attr"`
	Location struct {
		Path string `xml:"names,attr"`
	} `xml:"sheetpath"`
	Package    string `xml:"footprint"`
	Value      string `xml:"value"`
	Properties []struct {
		Name string `xml:"name,attr"`
	} `xml:"property"`
}

// Share the KiCad reader between validation of exported sheets and explicit
// imports. Match by reference and pin number, never by transient net codes.
func readSheet(ctx context.Context, cli, path string) (map[string]sheetPart, map[terminal]string, error) {
	dir, err := os.MkdirTemp("", "pcb-sheet-*")
	if err != nil {
		return nil, nil, err
	}
	defer os.RemoveAll(dir)
	file := filepath.Join(dir, "nets.xml")
	if log, err := workerCommand(ctx, cli, "sch", "export", "netlist", "--format", "kicadxml", "--output", file, path).CombinedOutput(); err != nil {
		return nil, nil, fmt.Errorf("KiCad schematic check: %w %.500s", err, log)
	}
	if stat, err := os.Stat(file); err != nil || stat.Size() > maxFrame {
		return nil, nil, fmt.Errorf("missing or oversized netlist")
	}
	raw, err := os.ReadFile(file)
	if err != nil {
		return nil, nil, err
	}
	var result struct {
		Parts []sheetPart `xml:"components>comp"`
		Nets  []struct {
			Name  string     `xml:"name,attr"`
			Nodes []terminal `xml:"node"`
		} `xml:"nets>net"`
	}
	if err = xml.Unmarshal(raw, &result); err != nil {
		return nil, nil, err
	}
	refs := map[string]sheetPart{}
	pins := map[terminal]string{}
	for _, part := range result.Parts {
		if _, ok := refs[part.Ref]; ok {
			return nil, nil, fmt.Errorf("duplicate reference %s", part.Ref)
		}
		refs[part.Ref] = part
	}
	for _, net := range result.Nets {
		if len(net.Nodes) == 1 && strings.HasPrefix(net.Name, "unconnected-") {
			net.Name = ""
		}
		for _, node := range net.Nodes {
			if _, ok := pins[node]; ok {
				return nil, nil, fmt.Errorf("duplicate pin %s.%s", node.Ref, node.Pin)
			}
			pins[node] = net.Name
		}
	}
	return refs, pins, nil
}

// Use the same plan preview as manual placement to obtain the exact pad UUIDs.
// Parts are staged on a grid. Final physical placement remains a board edit.
func stageParts(data obj, parts map[string]sheetPart, dir, tx string) ([]obj, error) {
	lib, err := scanLibrary(dir)
	if err != nil {
		return nil, err
	}
	if len(parts) > 1000 {
		return nil, fmt.Errorf("too many parts for one transaction")
	}
	var total int
	var ops []obj
	cols := int(math.Ceil(math.Sqrt(float64(len(parts)))))
	outline, _ := data["mechanical"].(obj)["outline"].(obj)
	points, _ := outline["points"].([]any)
	if len(points) < 3 {
		return nil, fmt.Errorf("create a board outline before importing")
	}
	var minX, minY, maxX, maxY int64
	for i, raw := range points {
		pt := raw.([]any)
		x, _ := strconv.ParseInt(pt[0].(string), 10, 64)
		y, _ := strconv.ParseInt(pt[1].(string), 10, 64)
		if i == 0 {
			minX, minY, maxX, maxY = x, y, x, y
		}
		minX, minY, maxX, maxY = min(x, minX), min(y, minY), max(x, maxX), max(y, maxY)
	}
	at := func(lo, hi int64, slot int) string {
		return strconv.FormatInt(lo+(hi-lo)*int64(2*slot+1)/int64(2*cols), 10) + "nm"
	}
	sheets := map[string]string{"": ""}
	for i, ref := range slices.Sorted(maps.Keys(parts)) {
		p := parts[ref]
		for _, prop := range p.Properties {
			switch prop.Name {
			case "dnp", "exclude_from_bom", "exclude_from_board":
				return nil, fmt.Errorf("unsupported assembly flag on %s", ref)
			}
		}
		module, err := lib.module(p.Package)
		if err != nil {
			return nil, fmt.Errorf("%s: %w", ref, err)
		}
		total += len(module)
		if total > maxFrame {
			return nil, fmt.Errorf("footprint data exceeds session limit")
		}
		position := []string{at(minX, maxX, i%cols), at(minY, maxY, i/cols)}
		op := obj{"id": sheetID(tx + "/" + ref), "op": "addFootprint", "ref": ref, "value": p.Value, "package": p.Package, "module": module, "position": position}
		path := ""
		for _, name := range strings.Split(strings.Trim(p.Location.Path, "/"), "/") {
			if name == "" {
				continue
			}
			parent := sheets[path]
			path += "/" + name
			if sheets[path] == "" {
				sheets[path] = sheetID(tx + "/sheet" + path)
				ops = append(ops, obj{"op": "setSheet", "id": sheets[path], "name": name, "parent": parent})
			}
			op["sheet"] = sheets[path]
		}
		ops = append(ops, op)
	}
	return ops, nil
}

func syncSheet(ctx context.Context, board string, req obj) (obj, error) {
	path, _ := req["input"].(string)
	if !strings.EqualFold(filepath.Ext(path), ".kicad_sch") {
		return failure(2, "choose a .kicad_sch file"), nil
	}
	path, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	state, err := call(ctx, board, obj{"command": "inspect"})
	if err != nil || state["ok"] != true {
		return state, err
	}
	if rev, ok := req["revision"]; ok && rev != state["revision"] {
		return failure(4, "stale board revision"), nil
	}
	info := findKiCad(ctx)
	if info["reason"] != nil {
		return failure(3, info["reason"].(string)), nil
	}
	parts, pins, err := readSheet(ctx, info["path"].(string), path)
	if err != nil {
		return nil, err
	}
	data := state["data"].(obj)
	var id [16]byte
	if _, err = rand.Read(id[:]); err != nil {
		return nil, err
	}
	tx := hex.EncodeToString(id[:])
	preview := func(ops []obj) (obj, error) {
		plan := obj{"baseRevision": state["revision"], "boardId": data["boardId"], "transaction": tx, "operations": ops}
		return call(ctx, board, obj{"command": "plan", "plan": plan})
	}
	var ops []obj
	footprints := data["footprints"].([]any)
	if len(footprints) == 0 && len(parts) > 0 {
		dir, _ := req["directory"].(string)
		ops, err = stageParts(data, parts, dir, tx)
		if err != nil {
			return failure(5, err.Error()), nil
		}
		result, err := preview(ops)
		if err != nil || result["ok"] != true {
			return result, err
		}
		for _, item := range result["data"].(obj)["changes"].([]any) {
			if fp, ok := item.(obj)["afterFootprint"].(obj); ok {
				footprints = append(footprints, fp)
			}
		}
	}
	codes := map[string]string{"": "0"}
	next := 1
	for _, raw := range data["nets"].([]any) {
		n := raw.(obj)
		id := n["id"].(string)
		codes[n["name"].(string)] = id
		num, _ := strconv.Atoi(id)
		next = max(next, num+1)
	}
	matched := map[terminal]bool{}
	for _, item := range footprints {
		part := item.(obj)
		ref := part["ref"].(string)
		source, ok := parts[ref]
		if !ok || part["package"] != source.Package || part["value"] != source.Value {
			return failure(5, "Reference, value or footprint mismatch at "+ref), nil
		}
		delete(parts, ref)
		for _, raw := range part["pads"].([]any) {
			pin := raw.(obj)
			key := terminal{ref, pin["number"].(string)}
			if key.Pin == "" || pin["kind"] == "np_thru_hole" {
				continue
			}
			name, ok := pins[key]
			if !ok {
				return failure(5, "Missing pin "+ref+"."+key.Pin), nil
			}
			matched[key] = true
			if code, ok := codes[name]; ok && (code == pin["net"] || code == "0" && pin["net"] == "") {
				continue
			}
			if _, ok = codes[name]; !ok {
				codes[name] = strconv.Itoa(next)
				next++
				ops = append(ops, obj{"op": "addNet", "id": codes[name], "name": name})
			}
			ops = append(ops, obj{"op": "assignPadNet", "id": pin["id"], "net": codes[name]})
		}
	}
	if len(parts) != 0 || len(pins) != len(matched) {
		return failure(5, "Schematic contains unmatched parts or pins"), nil
	}
	if len(ops) == 0 {
		state["data"] = obj{"unchanged": true, "changes": []obj{}}
		return state, nil
	}
	return preview(ops)
}
