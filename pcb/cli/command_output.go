package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"github.com/spf13/cobra"
)

func boardCommand(name string) bool {
	return !strings.Contains("|version|schema|doctor|new|library|symbols|asset|", "|"+name+"|")
}
func boardArguments(args []string, board *string, target *string) error {
	if target != nil && *board != "" && len(args) == 1 {
		if *target != "" {
			return errors.New("target specified twice")
		}
		*target = args[0]
	} else if len(args) > 0 {
		if *board != "" {
			return errors.New("use a board argument or --board, not both")
		}
		*board = args[0]
		if target != nil && len(args) == 2 {
			if *target != "" {
				return errors.New("target specified twice")
			}
			*target = args[1]
		}
	}
	if target != nil && *target == "" {
		return errors.New("get needs an exact reference or UUID")
	}
	return nil
}

// Stage JSON beside its destination; publishDir guarantees no replacement.
type jsonArtifact struct {
	path, temp string
	file       *os.File
}

func newJSONArtifact(path string) (*jsonArtifact, error) {
	abs, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	if _, err = os.Lstat(abs); !os.IsNotExist(err) {
		if err == nil {
			err = os.ErrExist
		}
		return nil, &os.PathError{Op: "create new report", Path: abs, Err: err}
	}
	f, err := os.CreateTemp(filepath.Dir(abs), ".pcb-json-")
	if err != nil {
		return nil, err
	}
	return &jsonArtifact{abs, f.Name(), f}, nil
}
func (a *jsonArtifact) close() {
	if a != nil {
		a.file.Close()
		os.Remove(a.temp)
	}
}
func (a *jsonArtifact) commit(value any) error {
	if err := json.NewEncoder(a.file).Encode(value); err != nil {
		return err
	}
	if err := a.file.Sync(); err != nil {
		return err
	}
	if err := a.file.Close(); err != nil {
		return err
	}
	return publishDir(a.temp, a.path)
}
func writeNewJSON(path string, value any) error {
	a, err := newJSONArtifact(path)
	if err != nil {
		return err
	}
	defer a.close()
	return a.commit(value)
}

type commandOutput struct {
	Brief         bool
	Report        string
	command       string
	planPath      string
	report        *jsonArtifact
	directory     string
	offset, limit int
	failureCode   int
}

func planCommand(name string) bool {
	return name == "plan" || name == "sync" || name == "diff" || name == "apply"
}
func (o *commandOutput) prepare(cmd *cobra.Command, _ []string) error {
	o.command = strings.TrimPrefix(cmd.CommandPath(), cmd.Root().Name()+" ")
	if !o.Brief && o.Report == "" {
		return nil
	}
	switch o.command {
	case "status", "get", "inspect", "query", "schematic", "library", "symbols", "plan", "sync", "diff", "apply", "history", "undo", "redo", "save", "catalog search", "catalog show":
	default:
		return errors.New("--brief/--report is unavailable for this command")
	}
	if o.Brief && cmd.Flags().Lookup("limit") != nil && !cmd.Flags().Changed("limit") {
		if err := cmd.Flags().Set("limit", "20"); err != nil {
			return err
		}
	}
	o.offset, _ = cmd.Flags().GetInt("offset")
	o.limit, _ = cmd.Flags().GetInt("limit")
	o.planPath, _ = cmd.Flags().GetString("output")
	if planCommand(o.command) && o.Report != "" && o.planPath != "" {
		a, _ := filepath.Abs(o.Report)
		b, _ := filepath.Abs(o.planPath)
		if a == b {
			return errors.New("--report and --output must be different files")
		}
	}
	if o.Report == "" && o.Brief && (planCommand(o.command) || o.command == "undo" || o.command == "redo" || o.command == "history") {
		var err error
		o.directory, err = os.MkdirTemp("", "pcb-report-")
		if err != nil {
			o.failureCode = 3
			return err
		}
		o.Report = filepath.Join(o.directory, "report.json")
	}
	if o.Report != "" {
		var err error
		o.report, err = newJSONArtifact(o.Report)
		if err != nil {
			o.failureCode = 3
			if os.IsExist(err) {
				o.failureCode = 4
			}
		}
		return err
	}
	return nil
}
func (o *commandOutput) close() {
	o.report.close()
	if o.directory != "" {
		os.Remove(o.directory)
	} // Remove only an empty failed-job directory.
}
func (o *commandOutput) finish(result obj) obj {
	if o.report != nil {
		if err := o.report.commit(result); err != nil {
			wasOK := result["ok"] == true
			result["ok"] = false
			data, _ := result["data"].(obj)
			if data == nil {
				data = obj{}
				result["data"] = data
			}
			data["operationSucceeded"] = wasOK
			items, _ := result["errors"].([]obj)
			if items == nil {
				for _, v := range renderList(result["errors"]) {
					items = append(items, v)
				}
			}
			result["errors"] = append(items, obj{"code": 3, "message": "report publication failed: " + err.Error()})
		} else {
			data, _ := result["data"].(obj)
			if data == nil {
				data = obj{}
				result["data"] = data
			}
			data["report"] = o.report.path
		}
	}
	if o.Brief && result["data"] != nil {
		// Normalize Go-produced lists and core-produced JSON through the same projector.
		raw, _ := json.Marshal(result["data"])
		var data obj
		json.Unmarshal(raw, &data)
		result["data"] = o.summary(data)
	}
	return result
}
func pick(value obj, names ...string) obj {
	out := obj{}
	for _, name := range names {
		if v, ok := value[name]; ok {
			out[name] = v
		}
	}
	return out
}
func briefFootprint(item obj) obj {
	out := pick(item, "id", "ref", "value", "package", "position", "angle", "layer", "locked", "capabilities", "movable", "rotatable", "flippable", "lockable", "groups", "geometryIssues", "dnp", "inBom", "padCount")
	if pads, ok := item["pads"].([]any); ok {
		out["padCount"] = len(pads)
	}
	return out
}
func briefRow(item obj) obj {
	if item["pads"] != nil || item["padCount"] != nil {
		return briefFootprint(item)
	}
	if item["footprint"] != nil && item["number"] != nil {
		return pick(item, "id", "ref", "footprint", "number", "local", "position", "angle", "size", "layers", "kind", "net", "name", "netEditable", "pinType", "drillSize")
	}
	if definition, ok := item["definition"].(obj); ok {
		return obj{"key": item["key"], "prefix": definition["prefix"], "pinCount": len(renderObject(definition["pins"]))}
	}
	if item["provider"] != nil {
		out := pick(item, "provider", "sku", "manufacturer", "mpn", "package", "source", "rights", "fetchedAt", "validUntil", "stock", "moq", "orderMultiple", "currency", "prices", "assembly", "service", "class", "setupFee", "asset")
		out["parameterCount"] = len(renderObject(item["parameters"]))
		return out
	}
	if pins, ok := item["pins"].([]any); ok {
		out := pick(item, "id", "ref", "footprint", "model", "value", "package", "position", "sheet", "unit", "geometryComplete", "dnp", "inBom")
		out["pinCount"] = len(pins)
		return out
	}
	if item["fills"] != nil {
		return pick(item, "id", "layer", "net", "locked", "editable", "filled", "priority", "connection")
	}
	return item
}
func briefChange(c obj) obj {
	out := pick(c, "id", "op", "ref", "collection")
	omitted := []string{}
	for k, v := range c {
		if _, exists := out[k]; exists {
			continue
		}
		if k == "partSource" || k == "previousSource" || k == "padEdits" {
			omitted = append(omitted, k)
			continue
		}
		if item, ok := v.(obj); ok {
			if item["pads"] != nil {
				v = briefFootprint(item)
				omitted = append(omitted, k+".pads")
			}
			if _, exists := item["fills"]; exists {
				v = pick(item, "id", "layer", "net", "locked", "editable", "filled", "priority", "connection", "clearance", "minThickness", "points")
				omitted = append(omitted, k+".fills")
			}
		}
		raw, _ := json.Marshal(v)
		if len(raw) > 2048 {
			omitted = append(omitted, k)
		} else {
			out[k] = v
		}
	}
	if len(omitted) > 0 {
		sort.Strings(omitted)
		out["omittedFields"] = omitted
	}
	return out
}
func (o *commandOutput) summary(data obj) obj {
	command, planPath := o.command, o.planPath
	if command == "status" || command == "get" {
		return data
	}
	if command == "inspect" {
		if data["counts"] != nil {
			return data
		}
		out := pick(data, "boardId", "dirty", "stackup", "partsEnabled", "routingEnabled", "units", "zoneFillRequired", "report", "operationSucceeded")
		counts := obj{}
		for _, name := range []string{"footprints", "nets", "segments", "vias", "zoneItems", "mechanical", "silk"} {
			switch v := data[name].(type) {
			case []any:
				counts[name] = len(v)
			case obj:
				counts[name] = len(v)
			}
		}
		counts["zones"] = counts["zoneItems"]
		delete(counts, "zoneItems")
		counts["arcs"] = len(renderList(renderObject(data["preview3D"])["arcs"]))
		pads := 0
		for _, fp := range renderList(data["footprints"]) {
			p, _ := fp["pads"].([]any)
			pads += len(p)
		}
		counts["pads"] = pads
		out["counts"] = counts
		h := renderObject(data["history"])
		out["undo"], out["redo"] = h["undo"], h["redo"]
		return out
	}
	out := pick(data, "boardId", "dirty", "warnings", "report", "operationSucceeded", "total", "offset", "limit", "returned", "nextOffset", "skipped", "findings", "sheets", "checks", "fullDrc", "duplicate", "appliedRevision", "transaction", "saved", "cursor", "undo", "redo", "unchanged", "candidates")
	if command == "library" && data["footprint"] != nil {
		out["footprint"] = briefFootprint(renderObject(data["footprint"]))
		out["omittedFields"] = []string{"module", "geometryProfiles"}
		return out
	}
	if rows, ok := out["findings"].([]any); ok {
		out["findingScope"] = "schematic"
		out["findingCount"] = len(rows)
		out["findings"] = rows[:min(20, len(rows))]
		out["findingsTruncated"] = len(rows) > 20
	}
	if sheets, ok := out["sheets"].(obj); ok {
		keys := make([]string, 0, len(sheets))
		for id := range sheets {
			keys = append(keys, id)
		}
		sort.Strings(keys)
		page := obj{}
		for _, id := range keys[:min(20, len(keys))] {
			page[id] = sheets[id]
		}
		out["sheets"], out["sheetCount"], out["sheetsTruncated"] = page, len(keys), len(keys) > 20
	}
	if planCommand(command) {
		plan, _ := data["plan"].(obj)
		if plan != nil {
			out["transaction"] = plan["transaction"]
			out["boardId"] = plan["boardId"]
			out["baseRevision"] = plan["baseRevision"]
		}
		if planPath != "" {
			path, _ := filepath.Abs(planPath)
			out["planPath"] = path
		}
		changes := renderList(data["changes"])
		out["changeCount"] = len(changes)
		rows := []obj{}
		for _, c := range changes[:min(20, len(changes))] {
			rows = append(rows, briefChange(c))
		}
		out["changes"] = rows
		out["truncated"] = len(changes) > len(rows)
		connections := renderObject(data["connections"])
		out["connections"] = pick(connections, "complete", "reason", "kind", "mode", "gained", "lost", "retained", "zoneRefillRequired")
		c := out["connections"].(obj)
		for _, key := range []string{"affectedNets", "endpoints", "movedFootprints", "zoneContacts"} {
			if rows, ok := connections[key].([]any); ok {
				c[key+"Count"] = len(rows)
				c[key] = rows[:min(5, len(rows))]
				c[key+"Truncated"] = len(rows) > 5
			}
		}
		if net, ok := connections["netAnalysis"].(obj); ok {
			c["netAnalysis"] = pick(net, "complete")
			if rows, ok := net["nets"].([]any); ok {
				m := c["netAnalysis"].(obj)
				m["netCount"] = len(rows)
				m["nets"] = rows[:min(5, len(rows))]
				m["truncated"] = len(rows) > 5
			}
		}
		return out
	}
	if rows, ok := data["items"].([]any); ok {
		items := make([]any, len(rows))
		for i, v := range rows {
			if row, ok := v.(obj); ok {
				items[i] = briefRow(row)
			} else {
				items[i] = v
			}
		}
		out["items"] = items
		out["returned"] = len(items)
		if data["offset"] == nil {
			out["offset"] = o.offset
		}
		if data["limit"] == nil {
			out["limit"] = o.limit
		}
		if total, ok := data["total"].(float64); ok {
			out["nextOffset"] = nil
			if float64(o.offset+len(items)) < total {
				out["nextOffset"] = o.offset + len(items)
			}
		}
		return out
	}
	if rows, ok := data["transactions"].([]any); ok {
		out["transactionCount"] = len(rows)
		items := []obj{}
		for _, raw := range rows[max(0, len(rows)-20):] {
			row := raw.(obj)
			changes := renderList(row["changes"])
			v := obj{"transaction": row["transaction"], "changeCount": len(changes)}
			preview := []obj{}
			for _, c := range changes[:min(20, len(changes))] {
				preview = append(preview, briefChange(c))
			}
			v["changes"] = preview
			v["truncated"] = len(changes) > len(preview)
			items = append(items, v)
		}
		out["transactions"] = items
		out["truncated"] = len(rows) > 20
		return out
	}
	if command == "symbols" {
		models, _ := data["models"].(obj)
		keys := []string{}
		for k := range models {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		start := min(o.offset, len(keys))
		end := min(start+o.limit, len(keys))
		out["items"] = keys[start:end]
		out["total"] = len(keys)
		return out
	}
	return data
}
