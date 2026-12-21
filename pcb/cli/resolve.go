package main

import (
	"context"
	"encoding/json"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

type padSite struct {
	number string
	x, y   float64
}

func coords(v any) (float64, float64) {
	pair := v.([]any)
	x, _ := strconv.ParseFloat(pair[0].(string), 64)
	y, _ := strconv.ParseFloat(pair[1].(string), 64)
	return x / 1e6, y / 1e6
}

func sites(fp obj) []padSite {
	pads := fp["pads"].([]any)
	out := make([]padSite, len(pads))
	for i, raw := range pads {
		p := raw.(obj)
		x, y := coords(p["local"])
		if fp["layer"] == "B.Cu" {
			y = -y
		}
		out[i] = padSite{p["number"].(string), x, y}
	}
	return out
}

type partRequest struct {
	Manufacturer, MPN, Asset, Opening string
	EdgeMm                            *float64
}

func (s assetSpec) mismatch(w partRequest, fp obj, pads []padSite) string {
	if w.Manufacturer != "" && w.Manufacturer != s.Manufacturer || w.MPN != "" && w.MPN != s.MPN {
		return "manufacturer or MPN differs"
	}
	if s.Package != "" && s.Package != fp["package"] {
		return "package differs"
	}
	if len(s.Pads) != len(pads) || len(pads) == 0 {
		return "pad or anchor count differs"
	}
	if strings.Contains(strings.ToUpper(fp["package"].(string)), "USB") && (s.Opening == "" || s.EdgeMm == nil) {
		return "USB connector needs opening and board edge measurements"
	}
	if w.Opening != s.Opening {
		return "opening direction missing or different"
	}
	if (w.EdgeMm == nil) != (s.EdgeMm == nil) || w.EdgeMm != nil && math.Abs(*w.EdgeMm-*s.EdgeMm) > s.ToleranceMm {
		return "board edge offset missing or different"
	}
	used := make([]bool, len(pads))
	for _, pin := range s.Pads {
		found := false
		for j, p := range pads {
			if !used[j] && p.number == pin[0] && math.Hypot(p.x-pin[1].(float64), p.y-pin[2].(float64)) <= s.ToleranceMm {
				used[j], found = true, true
				break
			}
		}
		if !found {
			return fmt.Sprint("pad or anchor mismatch: ", pin[0])
		}
	}
	return ""
}

type catalogParts struct {
	assets     map[string]*partAsset
	byIdentity map[[2]string][]string
	requests   map[string]partRequest
	warnings   []string
	edge       obj
	supplies   supplyMap
}

func partCatalog(board string) catalogParts {
	c := catalogParts{assets: map[string]*partAsset{}, byIdentity: map[[2]string][]string{}, warnings: []string{}}
	path := strings.TrimSuffix(board, filepath.Ext(board)) + ".parts.json"
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		b, err := partFile(filepath.Dir(path), filepath.Base(path), "", 2<<20)
		if err != nil || json.Unmarshal(b, &c.requests) != nil {
			c.warnings = append(c.warnings, "Invalid "+filepath.Base(path))
			c.requests = nil
			return c
		}
	}
	if bindings, _, err := loadSourcing(board); err == nil {
		c.supplies = bindings
	} else {
		c.warnings = append(c.warnings, err.Error())
	}
	root := filepath.Join(filepath.Dir(board), "assets", "parts")
	ids, _ := os.ReadDir(root)
	for _, id := range ids {
		if !id.IsDir() || !assetKey.MatchString(id.Name()) {
			continue
		}
		versions, _ := os.ReadDir(filepath.Join(root, id.Name()))
		for _, v := range versions {
			if !v.IsDir() || !assetKey.MatchString(v.Name()) {
				continue
			}
			key := id.Name() + "/" + v.Name()
			a, err := loadPart(filepath.Join(root, key))
			if err != nil || a.Spec.ID != id.Name() || a.Spec.Version != v.Name() {
				c.warnings = append(c.warnings, "Invalid asset "+key)
				continue
			}
			c.assets[key] = a
			identity := [2]string{a.Spec.Manufacturer, a.Spec.MPN}
			if identity[0] != "" && identity[1] != "" {
				c.byIdentity[identity] = append(c.byIdentity[identity], key)
			}
		}
	}
	root = filepath.Join(filepath.Dir(board), "assets", "cad")
	ids, _ = os.ReadDir(root)
	for _, id := range ids {
		if !id.IsDir() || !assetKey.MatchString(id.Name()) {
			continue
		}
		versions, _ := os.ReadDir(filepath.Join(root, id.Name()))
		for _, version := range versions {
			if !version.IsDir() || !assetKey.MatchString(version.Name()) {
				continue
			}
			dir := filepath.Join(root, id.Name(), version.Name())
			b, e := partFile(dir, "cad.json", "", 2<<20)
			var m struct {
				Format, ID, Version string
				Model               struct{ Status, MeshHash, StepHash string }
			}
			if e != nil || json.Unmarshal(b, &m) != nil || m.Format != "pcb-authored-v1" || m.ID != id.Name() || m.Version != version.Name() || m.Model.Status == "missing" {
				continue
			}
			a, e := loadPart(filepath.Join(dir, "model"))
			if e != nil || a.MeshHash != m.Model.MeshHash || a.StepHash != m.Model.StepHash {
				c.warnings = append(c.warnings, "Invalid authored model "+id.Name()+"/"+version.Name())
				continue
			}
			c.assets["cad/"+id.Name()+"/"+version.Name()] = a
		}
	}
	return c
}

// Compare the installed pose against the first edge in the opening direction.
// Complex outlines require an explicit measurement in the project sidecar.
func edgeDistance(rect, fp obj, opening string) float64 {
	x, y := coords(fp["position"])
	x0, y0 := coords(rect["start"])
	x1, y1 := coords(rect["end"])
	angle, _ := strconv.ParseFloat(fp["angle"].(string), 64)
	dir := map[string]float64{"+X": 0, "+Y": 90, "-X": 180, "-Y": 270}[opening]
	if fp["layer"] == "B.Cu" {
		dir = -dir
	}
	s, c := math.Sincos((dir - angle) * math.Pi / 180)
	distance := func(a, b, p, d float64) float64 {
		if math.Abs(d) < 1e-9 {
			return math.Inf(1)
		}
		return math.Max((a-p)/d, (b-p)/d)
	}
	return math.Min(distance(x0, x1, x, c), distance(y0, y1, y, s))
}

func (c catalogParts) match(fp obj) (obj, *partAsset) {
	ref := fp["ref"].(string)
	w := c.requests[ref]
	id, _ := fp["id"].(string)
	if binding, ok := c.supplies[id]; ok {
		for _, pair := range [][2]string{{w.Manufacturer, binding.Manufacturer}, {w.MPN, binding.MPN}, {w.Asset, binding.Asset}} {
			if pair[0] != "" && pair[1] != "" && pair[0] != pair[1] {
				return obj{"id": fp["id"], "ref": ref, "status": "unresolved", "solid": false, "reason": "project and supplier selection conflict"}, nil
			}
		}
		if binding.Manufacturer != "" {
			w.Manufacturer = binding.Manufacturer
		}
		if binding.MPN != "" {
			w.MPN = binding.MPN
		}
		if binding.Asset != "" {
			w.Asset = binding.Asset
		}
	}
	r := obj{"ref": ref, "id": fp["id"], "status": "unresolved", "solid": false}
	if binding, ok := c.supplies[id]; ok {
		r["supplier"] = obj{"provider": binding.Provider, "sku": binding.SKU}
	}
	reject := func(msg string) (obj, *partAsset) { r["reason"] = msg; return r, nil }
	for key, dst := range map[string]*string{"manufacturer": &w.Manufacturer, "mpn": &w.MPN} {
		if value, _ := fp[key].(string); value != "" {
			if *dst != "" && *dst != value {
				return reject("conflicting " + key)
			}
			*dst = value
		}
	}
	if part, ok := fp["authoredPart"].(string); ok {
		key := "cad/" + part
		if w.Asset != "" && w.Asset != key {
			return reject("conflicting authored asset version")
		}
		w.Asset = key
	}
	pads := sites(fp)
	models, _ := fp["models"].([]any)
	if len(models) > 0 {
		spec := models[0].(obj)
		path := strings.ReplaceAll(spec["path"].(string), "\\", "/")
		path = strings.TrimPrefix(strings.TrimPrefix(path, "${KIPRJMOD}/"), "./")
		r["path"] = path
		if len(models) == 1 && spec["hidden"] == true {
			return reject("hidden STEP")
		}

		cad := strings.HasPrefix(path, "assets/cad/") && strings.HasSuffix(path, "/model/model.step")
		if (!strings.HasPrefix(path, "assets/parts/") || !strings.HasSuffix(path, "/model.step")) && !cad {
			r["status"], r["reason"] = "assigned", "External STEP. Run models to check solids."
			return r, nil
		}
		key := strings.TrimSuffix(strings.TrimPrefix(path, "assets/parts/"), "/model.step")
		if cad {
			key = "cad/" + strings.TrimSuffix(strings.TrimPrefix(path, "assets/cad/"), "/model/model.step")
		}
		if len(models) != 1 || spec["hidden"] == true || w.Asset != "" && w.Asset != key {
			return reject("conflicting or hidden assignment")
		}
		for _, axis := range []string{"offset", "rotate", "scale"} {
			want := 0.0
			if axis == "scale" {
				want = 1
			}
			values, _ := spec[axis].([]any)
			for _, v := range values {
				got, err := strconv.ParseFloat(fmt.Sprint(v), 64)
				if err != nil || got != want {
					return reject("non-default asset transform")
				}
			}
		}
		w.Asset = key
	}
	keys := c.byIdentity[[2]string{w.Manufacturer, w.MPN}]
	if w.Asset != "" {
		if c.assets[w.Asset] == nil {
			return reject("asset version not found")
		}
		keys = []string{w.Asset}
	}
	var selected *partAsset
	selectedKey := ""
	for _, key := range keys {
		a := c.assets[key]
		s := a.Spec
		if c.edge != nil && s.EdgeMm != nil && math.Abs(edgeDistance(c.edge, fp, s.Opening)-*s.EdgeMm) > s.ToleranceMm {
			r["reason"] = "installed board edge distance differs"
			continue
		}
		if reason := s.mismatch(w, fp, pads); reason != "" {
			if w.Asset != "" {
				return reject(reason)
			}
			r["reason"] = reason
			continue
		}
		if selected != nil {
			return reject("multiple matches: pin an asset version")
		}
		selected = a
		selectedKey = key
	}
	if selected != nil {
		a := selected
		if len(models) > 0 && !a.Solid {
			return reject("preview has no verified STEP")
		}
		delete(r, "reason")
		r["asset"] = selectedKey
		r["solid"] = a.Solid
		r["status"] = "provisional"
		if a.Solid {
			r["status"] = "exact"
			if w.Asset != "" {
				r["status"] = "assigned"
			}
			r["step"] = "assets/parts/" + r["asset"].(string) + "/model.step"
			if strings.HasPrefix(selectedKey, "cad/") {
				r["step"] = "assets/" + selectedKey + "/model/model.step"
			}
		}
		return r, a
	}
	if r["reason"] != nil {
		return r, nil
	}
	if dims := standard(fp, pads); dims != nil {
		r["status"], r["dimensionsMm"] = "standard", dims
	} else if len(pads) > 0 {
		r["status"], r["reason"] = "provisional", "estimated from footprint"
	} else {
		return reject("no pads")
	}
	return r, nil
}

// Share one mesh per asset version across all instances in a snapshot.
func resolveParts(board string, data obj, visual bool) obj {
	c := partCatalog(board)
	if edges, _ := data["outline"].([]any); len(edges) == 1 && edges[0].(obj)["kind"] == "gr_rect" {
		c.edge = edges[0].(obj)
	}
	meshes := obj{}
	counts := map[string]int{"assigned": 0, "exact": 0, "standard": 0, "provisional": 0, "unresolved": 0}
	items := []obj{}
	for _, raw := range data["footprints"].([]any) {
		fp := raw.(obj)
		r, a := c.match(fp)
		if a != nil {
			key := r["asset"].(string)
			if _, ok := meshes[key]; !ok {
				mesh, err := a.mesh()
				if err != nil {
					c.warnings = append(c.warnings, key+": "+err.Error())
					meshes[key] = nil
				} else {
					meshes[key] = mesh
				}
			}
			if meshes[key] == nil {
				r["status"], r["solid"], r["reason"] = "unresolved", false, "invalid asset"
				delete(r, "asset")
				delete(r, "step")
			}
		}
		if r["status"] == "unresolved" && len(c.warnings) < 50 {
			c.warnings = append(c.warnings, fmt.Sprintf("%s: %s", fp["ref"], r["reason"]))
		}
		if visual {
			fp["visual"] = r
		}
		if fp["dnp"] == true || fp["inBom"] == false {
			r["excluded"] = true
		} else {
			counts[r["status"].(string)]++
		}
		items = append(items, r)
	}
	if visual {
		data["assetMeshes"] = meshes
	}
	return obj{"items": items, "counts": counts, "warnings": c.warnings}
}

func resolveBoard(ctx context.Context, board string, revision any) (obj, error) {
	reply, err := readRevision(ctx, board, obj{"command": "inspect"}, revision)
	if err == nil && reply["ok"] == true {
		reply["data"] = resolveParts(board, reply["data"].(obj), false)
	}
	return reply, err
}

// Load external STEP only on an explicit 3D request. Ordinary editor polling
// uses the project mesh cache and never starts the optional CAD interpreter.
func resolveView(ctx context.Context, board string, data obj, loadSTEP bool) obj {
	report := resolveParts(board, data, true)
	if !loadSTEP {
		return report
	}
	var external []obj
	for _, raw := range data["footprints"].([]any) {
		fp := raw.(obj)
		v := fp["visual"].(obj)
		if v["status"] == "assigned" && v["asset"] == nil {
			external = append(external, fp)
		}
	}
	if len(external) == 0 {
		return report
	}
	result, err := geometryWorker(ctx, obj{"board": board, "parts": external, "local": true})
	warnings := report["warnings"].([]string)
	if err != nil || result["error"] != nil {
		warnings = append(warnings, "Cannot load external STEP. Check PCB_REVIEW_PYTHON.")
	} else {
		for _, issue := range result["issues"].([]any) {
			warnings = append(warnings, issue.(string))
		}
		for _, fp := range external {
			if mesh := result["meshes"].(obj)[fp["id"].(string)]; mesh != nil {
				fp["mesh"] = []any{mesh}
				fp["visual"].(obj)["reason"] = "STEP preview. Use models for interference."
			}
		}
	}
	report["warnings"] = warnings
	return report
}
