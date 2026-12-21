package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

// Stable IDs keep exports of an unchanged sheet identical.
func sheetID(s string) string {
	h := sha256.Sum256([]byte(s))
	h[6] = h[6]&15 | 80
	h[8] = h[8]&63 | 128
	return fmt.Sprintf("%x-%x-%x-%x-%x", h[:4], h[4:6], h[6:8], h[8:10], h[10:16])
}

type terminal struct {
	Ref string `xml:"ref,attr"`
	Pin string `xml:"pin,attr"`
}

type sheetPage struct {
	file, uuid, instance, namePath string
	lib, body                      strings.Builder
	children                       int
}

func childFile(id string) string { return "sheet-" + id + ".kicad_sch" }

// Sheet symbols identify instances. Each child file has its own document UUID.
func hierarchy(base string, sheets obj) map[string]*sheetPage {
	root := sheetID(base)
	pages := map[string]*sheetPage{"": {file: base + ".kicad_sch", uuid: root, instance: "/" + root, namePath: "/"}}
	var add func(string) *sheetPage
	add = func(id string) *sheetPage {
		if p := pages[id]; p != nil {
			return p
		}
		s := sheets[id].(obj)
		parent := add(s["parent"].(string))
		name := s["name"].(string)
		p := &sheetPage{file: childFile(id), uuid: sheetID("doc/" + id), instance: parent.instance + "/" + id, namePath: parent.namePath + name + "/"}
		pages[id] = p
		x, y := 15+(parent.children%5)*52, 150+(parent.children/5)*26
		parent.children++
		fmt.Fprintf(&parent.body, ` (sheet (at %d %d) (size 44 14) (stroke (width 0) (type default)) (fill (color 0 0 0 0)) (uuid %q)
 (property "Sheetname" %q (at %d %d 0) (effects (font (size 1.27 1.27)) (justify left bottom)))
 (property "Sheetfile" %q (at %d %d 0) (effects (font (size 1.27 1.27)) hide))
 (instances (project %q (path %q (page %q)))))
`, x, y, id, name, x, y-1, p.file, x, y+15, base, parent.instance, strconv.Itoa(len(pages)))
		return p
	}
	for _, id := range slices.Sorted(maps.Keys(sheets)) {
		add(id)
	}
	return pages
}

func writeSchematic(ctx context.Context, cli, path string, sheet obj) error {
	if sheet["project"] != nil {
		return writeRetainedSchematic(ctx, cli, path, sheet)
	}
	base := strings.TrimSuffix(filepath.Base(path), ".kicad_sch")
	pages := hierarchy(base, sheet["sheets"].(obj))
	starterUsed := false
	expected := map[terminal]string{}
	refs := map[string]sheetPart{}
	seen := map[string]string{}
	mm := func(v any) float64 { n, _ := strconv.ParseInt(v.(string), 10, 64); return float64(n) / 1e6 }
	const font = "(effects (font (size 1.27 1.27)))"
	for _, v := range sheet["symbols"].([]any) {
		fp := v.(obj)
		ref, id := fp["ref"].(string), fp["id"].(string)
		physical, _ := fp["footprint"].(string)
		if physical == "" {
			physical = id
		}
		unit := 1
		if n, ok := fp["unit"].(float64); ok {
			unit = int(n)
		}
		first := seen[ref] == ""
		page := pages[fp["sheet"].(string)]
		libs, parts := &page.lib, &page.body
		starterUsed = starterUsed || strings.HasPrefix(fp["package"].(string), "Starter:")
		if (seen[ref] != "" && seen[ref] != physical) || ref == "?" || ref == "" {
			return fmt.Errorf("invalid or duplicate schematic reference %q", ref)
		}
		seen[ref] = physical
		expectedPart := sheetPart{Ref: ref, Value: fp["value"].(string), Package: fp["package"].(string)}
		expectedPart.Location.Path = page.namePath
		refs[ref] = expectedPart
		pos := fp["position"].([]any)
		x, y, h := mm(pos[0]), mm(pos[1]), mm(fp["halfHeight"])
		name := "P_" + strings.ReplaceAll(physical, "-", "")
		lib := "PCBStudio:" + name
		definition := obj(nil)
		if key, ok := fp["definitionRef"].(string); ok {
			definition, _ = sheet["definitions"].(obj)[key].(obj)
		}
		if definition != nil && first {
			renamed, err := call(ctx, "", obj{"command": "renameSymbol", "source": definition["source"], "name": lib})
			if err != nil {
				return err
			}
			if renamed["ok"] != true {
				return fmt.Errorf("invalid symbol definition")
			}
			fmt.Fprintln(libs, renamed["data"])
		}
		if definition == nil {
			fmt.Fprintf(libs, " (symbol %q (pin_names (offset 0.75)) (in_bom yes) (on_board yes)\n", lib)
			fmt.Fprintf(libs, " (property \"Reference\" \"U\" (at 0 %.6f 0) %s) (property \"Value\" %q (at 0 %.6f 0) %s)\n", h+2.54, font, fp["value"], -h-2.54, font)
			fmt.Fprintf(libs, " (symbol %q", name+"_0_1")
			paths := fp["strokes"].([]any)
			if len(paths) == 0 {
				fmt.Fprintf(libs, " (rectangle (start -7.62 %.6f) (end 7.62 %.6f) (stroke (width 0.254) (type default)) (fill (type background)))", h, -h)
			}
			for _, line := range paths {
				libs.WriteString(" (polyline (pts")
				for _, point := range line.([]any) {
					p := point.([]any)
					fmt.Fprintf(libs, " (xy %.6f %.6f)", p[0].(float64)*1.27, -p[1].(float64)*1.27)
				}
				libs.WriteString(") (stroke (width 0.254) (type default)) (fill (type none)))")
			}
			fmt.Fprintf(libs, ") (symbol %q\n", name+"_1_1")
		}
		var pins strings.Builder
		for _, p := range fp["pins"].([]any) {
			pin := p.(obj)
			off := pin["offset"].([]any)
			dx, dy := mm(off[0]), mm(off[1])
			num, net := pin["number"].(string), pin["name"].(string)
			angle, align := 0, "left"
			if dx > 0 {
				angle, align = 180, "right"
			}
			kind := pin["type"].(string)
			switch kind {
			case "input", "output", "bidirectional", "tri_state", "passive", "free", "unspecified", "power_in", "power_out", "open_collector", "open_emitter", "no_connect":
			default:
				kind = "passive"
			}
			label := pin["label"].(string)
			if label == "" {
				label = "~"
			}
			if definition == nil {
				fmt.Fprintf(libs, " (pin %s line (at %.6f %.6f %d) (length 5.08) (name %q %s) (number %q %s))\n", kind, dx, -dy, angle, label, font, num, font)
			}
			key := id + "/" + num
			fmt.Fprintf(&pins, " (pin %q (uuid %q))", num, sheetID(key))
			if net == "" {
				continue
			}
			expected[terminal{ref, num}] = net
			fmt.Fprintf(parts, " (global_label %q (shape bidirectional) (at %.6f %.6f %d) (effects (font (size 1.27 1.27)) (justify %s)) (uuid %q))\n", net, x+dx, y+dy, 180-angle, align, sheetID("label/"+key))
		}
		if definition == nil {
			libs.WriteString(" ))\n")
		}
		flag := func(v any) string {
			if v == true {
				return "yes"
			}
			return "no"
		}
		fmt.Fprintf(parts, " (symbol (lib_id %q) (at %.6f %.6f 0) (unit %d) (in_bom %s) (on_board yes) (dnp %s) (uuid %q)\n", lib, x, y, unit, flag(fp["inBom"]), flag(fp["dnp"]), id)
		fmt.Fprintf(parts, " (property \"Reference\" %q (at %.6f %.6f 0) %s) (property \"Value\" %q (at %.6f %.6f 0) %s)\n", ref, x, y-h-2.54, font, fp["value"], x, y+h+2.54, font)
		fmt.Fprintf(parts, " (property \"Footprint\" %q (at %.6f %.6f 0) (effects (font (size 1.27 1.27)) hide))%s\n", fp["package"], x, y, pins.String())
		fmt.Fprintf(parts, " (instances (project %q (path %q (reference %q) (unit %d)))))\n", base, page.instance, ref, unit)
	}
	dir := filepath.Dir(path)
	var libs strings.Builder
	for _, id := range slices.Sorted(maps.Keys(pages)) {
		page := pages[id]
		index := ""
		if id == "" {
			index = ` (sheet_instances (path "/" (page "1")))`
		}
		doc := fmt.Sprintf("(kicad_sch (version 20250114) (generator \"pcb_studio\") (uuid %q) (paper \"A4\")\n (lib_symbols\n%s)\n%s%s)\n", page.uuid, page.lib.String(), page.body.String(), index)
		if err := os.WriteFile(filepath.Join(dir, page.file), []byte(doc), 0600); err != nil {
			return err
		}
		libs.WriteString(page.lib.String())
	}
	if err := writeSchematicLibraries(dir, base, libs.String()); err != nil {
		return err
	}

	if starterUsed {
		if err := writeStarter(dir); err != nil {
			return err
		}
	}
	// Do not publish a drawing that KiCad interprets as a different circuit.
	partsRead, actual, err := readSheet(ctx, cli, path)
	if err != nil {
		return err
	}
	for ref, part := range partsRead {
		want, ok := refs[ref]
		if !ok || want.Package != part.Package || want.Value != part.Value || want.Location != part.Location {
			return fmt.Errorf("schematic part mismatch at %s", ref)
		}
		delete(refs, ref)
	}
	if len(refs) > 0 {
		return fmt.Errorf("KiCad omitted schematic parts %v", refs)
	}
	for node, name := range actual {
		if expected[node] == "" && name == "" {
			delete(actual, node)
		}
	}
	if !maps.Equal(expected, actual) {
		for node, name := range expected {
			if actual[node] != name {
				return fmt.Errorf("schematic mismatch at %s.%s: expected %q, read %q. Check symbol spacing and net labels", node.Ref, node.Pin, name, actual[node])
			}
		}
		return fmt.Errorf("schematic contains unexpected connections")
	}
	return nil
}

func writeSchematicLibraries(dir, base, library string) error {
	// A standalone project lets KiCad resolve project-local library tables.
	project, err := json.Marshal(obj{"meta": obj{"filename": base + ".kicad_pro", "version": 1}})
	if err != nil {
		return err
	}
	symbols := strings.ReplaceAll(library, `(symbol "PCBStudio:`, `(symbol "`)
	for name, raw := range map[string]string{
		base + ".kicad_pro":   string(project),
		"sym-lib-table":       `(sym_lib_table (version 7) (lib (name "PCBStudio")(type "KiCad")(uri "${KIPRJMOD}/PCBStudio.kicad_sym")(options "")(descr "PCB Studio symbols")))`,
		"PCBStudio.kicad_sym": "(kicad_symbol_lib (version 20241209) (generator \"pcb_studio\")\n" + symbols + ")\n",
	} {
		if err = os.WriteFile(filepath.Join(dir, name), []byte(raw), 0600); err != nil {
			return err
		}
	}
	return nil
}

func sheetERC(ctx context.Context, cli, path string) (int, error) {
	file := filepath.Join(filepath.Dir(path), "erc.json")
	if log, err := workerCommand(ctx, cli, "sch", "erc", "--format", "json", "--output", file, path).CombinedOutput(); err != nil {
		return 0, fmt.Errorf("KiCad ERC: %w %.500s", err, log)
	}
	raw, err := os.ReadFile(file)
	if err != nil {
		return 0, err
	}
	var report struct {
		Sheets []struct{ Violations []json.RawMessage }
	}
	if err = json.Unmarshal(raw, &report); err != nil {
		return 0, err
	}
	if len(report.Sheets) == 0 {
		return 0, fmt.Errorf("empty KiCad ERC report")
	}
	count := 0
	for _, s := range report.Sheets {
		count += len(s.Violations)
	}
	return count, nil
}
