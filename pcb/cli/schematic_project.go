package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
)

// Keep document bytes once, with separate identities for reused sheet instances.
// KiCad supplies the electrical graph; our parser preserves its source geometry.
func loadSchematic(ctx context.Context, path string) (obj, bool, error) {
	project := obj{"root": "", "documents": obj{}, "pages": obj{}, "instances": obj{}}
	docs, pages, instances := project["documents"].(obj), project["pages"].(obj), project["instances"].(obj)
	parsed := map[string]obj{}
	total := 0
	preserve := false
	var visit func(string, string, string, string, string, []string) error
	visit = func(file, id, parent, name, instancePath string, ancestors []string) error {
		if len(pages) >= 256 || len(ancestors) >= 16 || slices.Contains(ancestors, file) {
			return fmt.Errorf("schematic hierarchy cycle or page limit")
		}
		doc := parsed[file]
		if doc == nil {
			source, err := readKiCadFile(file, ".kicad_sch", maxFrame)
			if err != nil {
				return err
			}
			total += len(source)
			if total > 8<<20 {
				return fmt.Errorf("schematic project exceeds session limit")
			}
			result, err := call(ctx, "", obj{"command": "readSchematic", "source": source})
			if err != nil {
				return err
			}
			if result["ok"] != true {
				return fmt.Errorf("unsupported schematic document: %v", result["errors"])
			}
			doc = result["data"].(obj)
			parsed[file] = doc
			uuid := doc["uuid"].(string)
			if old := docs[uuid]; old != nil && old.(obj)["source"] != source {
				return fmt.Errorf("duplicate schematic document UUID")
			}
			docs[uuid] = obj{"source": source}
			preserve = preserve || doc["preserve"] == true
		}
		uuid := doc["uuid"].(string)
		if id == "" {
			project["root"] = uuid
			instancePath = "/" + uuid
		}
		pages[id] = obj{"document": uuid, "parent": parent, "name": name, "path": instancePath}
		for _, raw := range doc["symbols"].([]any) {
			s := raw.(obj)
			ref := s["ref"].(string)
			if v := s["paths"].(obj)[instancePath]; v != nil {
				ref = v.(string)
			}
			key := sheetID("instance" + instancePath + "/" + s["id"].(string))
			instances[key] = obj{"document": uuid, "symbol": s["id"], "sheet": id, "footprint": "", "ref": ref}
		}
		for _, raw := range doc["children"].([]any) {
			s := raw.(obj)
			child := strings.ReplaceAll(s["file"].(string), "${KIPRJMOD}", filepath.Dir(path))
			if !filepath.IsAbs(child) {
				child = filepath.Join(filepath.Dir(file), child)
			}
			child = filepath.Clean(child)
			childID := s["id"].(string)
			if pages[childID] != nil {
				childID = sheetID(instancePath + "/" + childID)
			}
			if err := visit(child, childID, id, s["name"].(string), instancePath+"/"+s["id"].(string), append(slices.Clone(ancestors), file)); err != nil {
				return err
			}
		}
		return nil
	}
	if err := visit(path, "", "", "", "", nil); err != nil {
		return nil, false, err
	}
	encoded, err := call(ctx, "", obj{"command": "encodeSchematic", "project": project, "symbols": []obj{}})
	if err != nil {
		return nil, false, err
	}
	if encoded["ok"] != true {
		return nil, false, fmt.Errorf("cannot normalize schematic project: %v", encoded["errors"])
	}
	for id, raw := range docs {
		key := childFile(id)
		if id == project["root"] {
			key = "root"
		}
		raw.(obj)["source"] = encoded["data"].(obj)[key]
	}
	return project, preserve, nil
}

func retainedProject(data obj) obj {
	design, _ := data["design"].(obj)
	collection, _ := design["schematic"].(obj)
	project, _ := collection["project"].(obj)
	return project
}

func sourceMatches(project, previous obj) map[string]string {
	result := map[string]string{}
	if previous == nil {
		return result
	}
	old := previous["instances"].(obj)
	for id, raw := range project["instances"].(obj) {
		s := raw.(obj)
		if prior, ok := old[id].(obj); ok && prior["footprint"] != "" {
			physical := prior["footprint"].(string)
			if r := result[physical]; r != "" && r != s["ref"] {
				result[physical] = "!conflicting-units"
			} else {
				result[physical] = s["ref"].(string)
			}
		}
	}
	return result
}

func bindSchematic(project obj, footprints []obj) {
	refs := map[string]string{}
	for _, fp := range footprints {
		refs[fp["ref"].(string)] = fp["id"].(string)
	}
	for _, raw := range project["instances"].(obj) {
		s := raw.(obj)
		s["footprint"] = refs[s["ref"].(string)]
	}
}

// Re-encode only supported patches; preserve every other expression verbatim.
// Re-read with KiCad before publishing: stale board wiring must never be hidden.
func writeRetainedSchematic(ctx context.Context, cli, path string, sheet obj) error {
	result, err := call(ctx, "", obj{"command": "encodeSchematic", "project": sheet["project"], "symbols": sheet["symbols"]})
	if err != nil {
		return err
	}
	if result["ok"] != true {
		return fmt.Errorf("schematic encode: %v", result["errors"])
	}
	encoded := result["data"].(obj)
	base := strings.TrimSuffix(filepath.Base(path), ".kicad_sch")
	dir := filepath.Dir(path)
	for name, raw := range encoded {
		if name == "root" {
			name = base + ".kicad_sch"
		}
		if err := os.WriteFile(filepath.Join(dir, name), []byte(raw.(string)), 0600); err != nil {
			return err
		}
	}
	if err := writeSchematicLibraries(dir, base, ""); err != nil {
		return err
	}
	parts, pins, err := readSheet(ctx, cli, path)
	if err != nil {
		return err
	}
	expected := map[terminal]string{}
	refs := map[string]sheetPart{}
	for _, raw := range sheet["symbols"].([]any) {
		s := raw.(obj)
		if s["footprint"] == "" {
			continue
		}
		ref := s["ref"].(string)
		refs[ref] = sheetPart{Ref: ref, Value: s["value"].(string), Package: s["package"].(string)}
		for _, raw := range s["pins"].([]any) {
			p := raw.(obj)
			if p["name"] != "" {
				expected[terminal{ref, p["number"].(string)}] = p["name"].(string)
			}
		}
	}
	for ref, want := range refs {
		actual, ok := parts[ref]
		if !ok || actual.Package != want.Package || actual.Value != want.Value {
			return fmt.Errorf("schematic part mismatch at %s", ref)
		}
	}
	for key, name := range pins {
		if name == "" {
			delete(pins, key)
		}
	}
	if len(parts) != len(refs) || !reflect.DeepEqual(expected, pins) {
		return fmt.Errorf("retained schematic graph differs from board connections; edit the source and Sync before exporting")
	}
	return nil
}

// Compare against the current projected drawing, so reimporting our own export
// does not create a metadata-only edit after a symbol move or text change.
func sameSchematic(ctx context.Context, project, previous, circuit obj) bool {
	if previous == nil {
		return false
	}
	raw, err := call(ctx, "", obj{"command": "encodeSchematic", "project": previous, "symbols": circuit["symbols"]})
	if err != nil || raw["ok"] != true {
		return false
	}
	current := map[string]obj{}
	for _, v := range circuit["symbols"].([]any) {
		s := v.(obj)
		current[s["id"].(string)] = s
	}
	for id, v := range project["instances"].(obj) {
		old, ok := previous["instances"].(obj)[id].(obj)
		if !ok || old["footprint"] != v.(obj)["footprint"] {
			return false
		}
		s := current[id]
		if s == nil || s["ref"] != v.(obj)["ref"] {
			return false
		}
	}
	if len(project["instances"].(obj)) != len(previous["instances"].(obj)) || !reflect.DeepEqual(project["pages"], previous["pages"]) || project["root"] != previous["root"] {
		return false
	}
	encoded := raw["data"].(obj)
	if len(encoded) != len(project["documents"].(obj)) {
		return false
	}
	for id, v := range project["documents"].(obj) {
		key := childFile(id)
		if id == project["root"] {
			key = "root"
		}
		if encoded[key] != v.(obj)["source"] {
			return false
		}
	}
	return true
}
