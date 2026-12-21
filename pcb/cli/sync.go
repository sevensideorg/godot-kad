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
	"reflect"
	"slices"
	"strconv"
	"strings"
)

type sheetPart struct {
	Ref      string `xml:"ref,attr"`
	Location struct {
		Path string `xml:"names,attr"`
	} `xml:"sheetpath"`
	Stamps     string `xml:"tstamps"`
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

// KiCad can report success and silently omit components of a missing child.
// Before proposing removals check every sheet using the core's KiCad parser.
func checkSheets(ctx context.Context, root string) error {
	seen := map[string]bool{}
	queue := []string{root}
	for len(queue) > 0 {
		path := queue[0]
		queue = queue[1:]
		if seen[path] {
			continue
		}
		if len(seen) >= 1000 {
			return fmt.Errorf("too many child sheets")
		}
		seen[path] = true
		source, err := readKiCadFile(path, ".kicad_sch", maxFrame)
		if err != nil {
			return err
		}
		result, err := call(ctx, "", obj{"command": "sheetFiles", "source": source})
		if err != nil {
			return err
		}
		if result["ok"] != true {
			return fmt.Errorf("cannot verify sheet %s", path)
		}
		for _, file := range result["data"].([]any) {
			child := strings.ReplaceAll(file.(string), "${KIPRJMOD}", filepath.Dir(root))
			if !filepath.IsAbs(child) {
				child = filepath.Join(filepath.Dir(path), child)
			}
			queue = append(queue, filepath.Clean(child))
		}
	}
	return nil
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
	existing := data["footprints"].([]any)
	cols := int(math.Ceil(math.Sqrt(float64(len(parts) + len(existing)))))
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
	cell := func(lo, hi int64, v any) int {
		n, _ := strconv.ParseInt(v.(string), 10, 64)
		return min(cols-1, max(0, int((n-lo)*int64(cols)/max(1, hi-lo))))
	}
	occupied := map[int]bool{}
	for _, item := range existing {
		pos := item.(obj)["position"].([]any)
		occupied[cell(minX, maxX, pos[0])+cols*cell(minY, maxY, pos[1])] = true
	}
	type branch struct{ parent, name string }
	sheets := map[branch]string{}
	for id, raw := range data["circuit"].(obj)["sheets"].(obj) {
		s := raw.(obj)
		sheets[branch{s["parent"].(string), s["name"].(string)}] = id
	}
	slot := 0
	for _, ref := range slices.Sorted(maps.Keys(parts)) {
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
		for occupied[slot] {
			slot++
		}
		position := []string{at(minX, maxX, slot%cols), at(minY, maxY, slot/cols)}
		slot++
		op := obj{"id": sheetID(tx + "/" + ref), "op": "addFootprint", "ref": ref, "value": p.Value, "package": p.Package, "module": module, "position": position}
		parent := ""
		for _, name := range strings.Split(strings.Trim(p.Location.Path, "/"), "/") {
			if name == "" {
				continue
			}
			key := branch{parent, name}
			if sheets[key] == "" {
				sheets[key] = sheetID(tx + "/sheet/" + parent + "/" + name)
				ops = append(ops, obj{"op": "setSheet", "id": sheets[key], "name": name, "parent": parent})
			}
			parent = sheets[key]
			op["sheet"] = parent
		}
		ops = append(ops, op)
	}
	return ops, nil
}

// Remove matched references from parts so only additions need a library lookup.
func matchParts(data obj, parts map[string]sheetPart, keepExtra bool, identities map[string]string, update bool) ([]obj, []obj, error) {
	var ops []obj
	var footprints []obj
	seen := map[string]bool{}
	for _, item := range data["footprints"].([]any) {
		fp := item.(obj)
		ref := fp["ref"].(string)
		sourceRef := ref
		if identities[fp["id"].(string)] != "" {
			sourceRef = identities[fp["id"].(string)]
		}
		source, ok := parts[sourceRef]
		if fp["boardOnly"] == true {
			if ok {
				return nil, nil, fmt.Errorf("reference %s belongs to a board-only part", ref)
			}
			continue
		}
		key := strings.ToUpper(ref)
		if ref == "" || ref == "?" || seen[key] {
			return nil, nil, fmt.Errorf("missing or duplicate board reference: %s", ref)
		}
		seen[key] = true
		if !ok {
			if keepExtra {
				continue
			}
			if fp["movable"] != true {
				return nil, nil, fmt.Errorf("cannot remove locked or unsupported %s. Keep unmatched parts or resolve the conflict", ref)
			}
			ops = append(ops, obj{"op": "deleteFootprint", "id": fp["id"]})
			continue
		}
		if fp["package"] != source.Package || (!update && fp["value"] != source.Value) {
			return nil, nil, fmt.Errorf("value or footprint mismatch at %s", ref)
		}
		if update && (ref != source.Ref || fp["value"] != source.Value) {
			op := obj{"op": "setValue", "id": fp["id"], "value": source.Value}
			if ref != source.Ref {
				op["op"] = "setReference"
				op["ref"] = source.Ref
			}
			ops = append(ops, op)
		}
		fp = maps.Clone(fp)
		fp["ref"] = source.Ref
		footprints = append(footprints, fp)
		delete(parts, sourceRef)
	}
	return footprints, ops, nil
}

func wireParts(data obj, footprints []obj, pins map[terminal]string) ([]obj, error) {
	var ops []obj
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
	for _, part := range footprints {
		ref := part["ref"].(string)
		for _, raw := range part["pads"].([]any) {
			pin := raw.(obj)
			key := terminal{ref, pin["number"].(string)}
			if key.Pin == "" || pin["kind"] == "np_thru_hole" {
				continue
			}
			name, ok := pins[key]
			if !ok {
				return nil, fmt.Errorf("missing pin %s.%s", ref, key.Pin)
			}
			matched[key] = true
			code, exists := codes[name]
			if !exists {
				code = strconv.Itoa(next)
				codes[name] = code
				next++
				ops = append(ops, obj{"op": "addNet", "id": code, "name": name})
			}
			if code != pin["net"] && !(code == "0" && pin["net"] == "") {
				ops = append(ops, obj{"op": "assignPadNet", "id": pin["id"], "net": code})
			}
		}
	}
	if len(pins) != len(matched) {
		return nil, fmt.Errorf("schematic contains unmatched pins")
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
	project, preserve, err := loadSchematic(ctx, path)
	if err != nil {
		return failure(5, err.Error()), nil
	}
	parts, pins, err := readSheet(ctx, info["path"].(string), path)
	if err != nil {
		return nil, err
	}
	data := state["data"].(obj)
	previous := retainedProject(data)
	preserve = preserve || previous != nil
	var id [16]byte
	if _, err = rand.Read(id[:]); err != nil {
		return nil, err
	}
	tx := hex.EncodeToString(id[:])
	preview := func(ops []obj) (obj, error) {
		plan := obj{"baseRevision": state["revision"], "boardId": data["boardId"], "transaction": tx, "operations": ops}
		return call(ctx, board, obj{"command": "plan", "plan": plan})
	}
	identities := sourceMatches(project, previous)
	for _, ref := range identities {
		if ref == "!conflicting-units" {
			return failure(5, "Conflicting references across units of one physical part"), nil
		}
	}
	footprints, ops, err := matchParts(data, parts, req["keepExtra"] == true, identities, preserve)
	if err != nil {
		return failure(5, err.Error()), nil
	}
	if len(ops) > 0 {
		if err := checkSheets(ctx, path); err != nil {
			return failure(5, "Removal preview stopped: "+err.Error()), nil
		}
	}
	var staged obj
	if len(parts) > 0 {
		dir, _ := req["directory"].(string)
		if preserve {
			for ref, p := range parts {
				p.Location.Path = ""
				parts[ref] = p
			}
		}
		additions, err := stageParts(data, parts, dir, tx)
		if err != nil {
			return failure(5, err.Error()), nil
		}
		ops = append(ops, additions...)
		staged, err = preview(ops)
		if err != nil || staged["ok"] != true {
			return staged, err
		}
		for _, item := range staged["data"].(obj)["changes"].([]any) {
			if fp, ok := item.(obj)["afterFootprint"].(obj); ok {
				footprints = append(footprints, fp)
			}
		}
	}
	wiring, err := wireParts(data, footprints, pins)
	if err != nil {
		return failure(5, err.Error()), nil
	}
	if preserve {
		bindSchematic(project, footprints)
		if !reflect.DeepEqual(previous, project) && !sameSchematic(ctx, project, previous, data["circuit"].(obj)) {
			ops = append(ops, obj{"op": "setSchematic", "id": "project", "project": project})
		}
	}
	if !preserve && len(wiring) == 0 && staged != nil {
		return staged, nil
	}
	if len(ops)+len(wiring) == 0 {
		state["data"] = obj{"unchanged": true, "changes": []obj{}}
		return state, nil
	}
	return preview(append(ops, wiring...))
}
