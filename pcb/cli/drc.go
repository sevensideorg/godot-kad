package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sort"
	"strconv"
	"strings"
)

// Long-running checks only hold an immutable snapshot. The session broker
// remains available to the editor for polling, undo and further edits.
func workerCommand(ctx context.Context, path string, args ...string) *exec.Cmd {
	cmd := exec.CommandContext(ctx, path, args...)
	detach(cmd)
	return cmd
}

func findKiCad(ctx context.Context) obj {
	path, err := exec.LookPath("kicad-cli")
	if err != nil && runtime.GOOS == "windows" {
		if root := os.Getenv("ProgramFiles"); filepath.IsAbs(root) {
			path, err = exec.LookPath(filepath.Join(root, "KiCad", "9.0", "bin", "kicad-cli.exe"))
		}
	}
	info := obj{"found": err == nil, "path": path, "drc": false}
	if err != nil {
		info["reason"] = "KiCad 9 kicad-cli not found. Install KiCad 9 and add its bin folder to PATH."
		return info
	}
	v, err := workerCommand(ctx, path, "version").Output()
	version := strings.TrimSpace(string(v))
	info["version"] = version
	if err != nil || !strings.HasPrefix(version, "9.") {
		info["reason"] = "KiCad 9 kicad-cli required. Check pcb doctor for the detected version."
		return info
	}
	return info
}

func probeKiCad(ctx context.Context) obj {
	info := findKiCad(ctx)
	if info["reason"] != nil {
		return info
	}
	path := info["path"].(string)
	help, err := workerCommand(ctx, path, "pcb", "drc", "--help", "probe.kicad_pcb").CombinedOutput()
	if err != nil || !bytes.Contains(help, []byte("--format")) || !bytes.Contains(help, []byte("--all-track-errors")) || !bytes.Contains(help, []byte("--units")) {
		info["reason"] = "kicad-cli pcb drc lacks the required report options"
		return info
	}
	info["drc"] = true
	return info
}

type reportFinding struct {
	Type, Description, Severity string
	Items                       []struct {
		UUID, Description string
		Pos               *struct{ X, Y *float64 }
	}
}

func parseKiCad(raw []byte, source string) (obj, error) {
	var r struct {
		Units       string `json:"coordinate_units"`
		Version     string `json:"kicad_version"`
		Source      string
		Violations  []reportFinding
		Unconnected []reportFinding `json:"unconnected_items"`
	}
	if json.Unmarshal(raw, &r) != nil || r.Units != "mm" || !strings.HasPrefix(r.Version, "9.") || r.Violations == nil || r.Unconnected == nil || filepath.Base(r.Source) != source {
		return nil, errors.New("missing or incompatible KiCad 9 DRC report")
	}
	nm := func(x float64) string { return strconv.FormatInt(int64(math.Round(x*1e6)), 10) }
	findings := []any{}
	for _, issue := range append(r.Violations, r.Unconnected...) {
		if issue.Type == "" || issue.Severity == "" || issue.Description == "" {
			return nil, errors.New("incomplete KiCad finding")
		}
		kind := "other"
		switch issue.Type {
		case "clearance", "shorting_items", "hole_clearance", "copper_edge_clearance", "hole_to_hole":
			kind = "clearance"
		case "unconnected_items":
			kind = "unconnected"
		case "track_dangling", "via_dangling":
			kind = "dangling"
		}
		items := []any{}
		for _, i := range issue.Items {
			item := obj{"id": i.UUID, "description": i.Description}
			if i.Pos != nil && i.Pos.X != nil && i.Pos.Y != nil {
				item["position"] = []any{nm(*i.Pos.X), nm(*i.Pos.Y)}
			}
			items = append(items, item)
		}
		findings = append(findings, obj{"type": kind, "rule": issue.Type, "severity": issue.Severity, "description": issue.Description, "items": items})
	}
	return obj{"engine": "kicad", "version": r.Version, "findings": findings}, nil
}

// KiCad 9 CLI can silently skip malformed custom rules. Catch truncated
// expressions before launching it. Rule semantics are still KiCad's domain.
func balancedRules(raw []byte) bool {
	depth := 0
	var quoted, escaped, comment bool
	for _, c := range raw {
		switch {
		case comment:
			comment = c != '\n'
		case escaped:
			escaped = false
		case quoted && c == '\\':
			escaped = true
		case c == '"':
			quoted = !quoted
		case quoted:
			continue
		case c == '#':
			comment = true
		case c == '(':
			depth++
		case c == ')':
			depth--
			if depth < 0 {
				return false
			}
		}
	}
	return !quoted && depth == 0
}

func kiCadDRC(ctx context.Context, board, source string) (obj, error) {
	info := probeKiCad(ctx)
	if info["drc"] != true {
		return nil, errors.New(info["reason"].(string))
	}
	dir, err := os.MkdirTemp("", "pcb-drc-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(dir)
	project, err := copyProject(dir, board, source)
	if err != nil {
		return nil, err
	}
	return project.drc(ctx, info["path"].(string), filepath.Join(dir, "drc.json"))
}

type projectCopy struct {
	path   string
	rules  []string
	digest string
}

func copyProject(dir, board, source string) (projectCopy, error) {
	name := filepath.Base(board)
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte(source), 0600); err != nil {
		return projectCopy{}, err
	}
	base := strings.TrimSuffix(board, filepath.Ext(board))
	rules := []string{}
	hash := sha256.New()
	for _, ext := range []string{".kicad_pro", ".kicad_dru"} {
		file := base + ext
		stat, err := os.Stat(file)
		if os.IsNotExist(err) {
			continue
		}
		if err != nil {
			return projectCopy{}, err
		}
		if !stat.Mode().IsRegular() || stat.Size() > maxFrame {
			return projectCopy{}, fmt.Errorf("invalid project file %s", file)
		}
		raw, err := os.ReadFile(file)
		if err != nil {
			return projectCopy{}, err
		}
		if ext == ".kicad_pro" && !json.Valid(raw) {
			return projectCopy{}, errors.New("invalid .kicad_pro JSON")
		}
		if ext == ".kicad_dru" && !balancedRules(raw) {
			return projectCopy{}, errors.New("unbalanced .kicad_dru expressions")
		}
		if err = os.WriteFile(filepath.Join(dir, filepath.Base(file)), raw, 0600); err != nil {
			return projectCopy{}, err
		}
		rules = append(rules, filepath.Base(file))
		fmt.Fprintf(hash, "%s:%d:", ext, len(raw))
		hash.Write(raw)
	}
	if strings.Contains(source, `(footprint "Starter:`) {
		if err := writeStarter(dir); err != nil {
			return projectCopy{}, err
		}
	}
	if err := copyFootprintTable(dir, board); err != nil {
		return projectCopy{}, err
	}
	return projectCopy{path, rules, fmt.Sprintf("%x", hash.Sum(nil))}, nil
}

func (p projectCopy) drc(ctx context.Context, cli, report string) (obj, error) {
	path := p.path
	name := filepath.Base(path)
	dir := filepath.Dir(path)
	cmd := workerCommand(ctx, cli, "pcb", "drc", "--format", "json", "--units", "mm", "--all-track-errors", "--output", report, path)
	cmd.Dir = dir
	log, err := cmd.CombinedOutput()
	if err != nil {
		return nil, fmt.Errorf("KiCad DRC failed (%v) %.500s", err, log)
	}
	stat, err := os.Stat(report)
	if err != nil || stat.Size() > maxFrame {
		return nil, errors.New("missing or oversized KiCad report")
	}
	raw, err := os.ReadFile(report)
	if err != nil {
		return nil, err
	}
	data, err := parseKiCad(raw, name)
	if err != nil {
		return nil, err
	}
	data["ruleFiles"] = p.rules
	data["ruleDigest"] = p.digest
	data["log"] = strings.TrimSpace(string(log))
	return data, nil
}

// Identity is per rule and participating UUIDs. Repeated violations get an
// occurrence index so the result remains a multiset across successive runs.
func summarizeDRC(data obj) {
	counts := obj{"clearance": 0, "unconnected": 0, "dangling": 0, "other": 0}
	seen := map[string]int{}
	for _, f := range data["findings"].([]any) {
		row := f.(obj)
		kind := row["type"].(string)
		counts[kind] = counts[kind].(int) + 1
		var ids []string
		for _, raw := range row["items"].([]any) {
			item := raw.(obj)
			id, _ := item["id"].(string)
			if id == "" {
				id = fmt.Sprint(item["description"], item["position"])
			}
			ids = append(ids, id)
		}
		sort.Strings(ids)
		key := fmt.Sprint(kind, "/", row["rule"], "/", strings.Join(ids, ","))
		if len(ids) == 0 || kind == "dangling" {
			key += fmt.Sprint(row["description"], row["items"])
		}
		seen[key]++
		row["key"] = fmt.Sprintf("%x-%d", sha256.Sum256([]byte(key)), seen[key])
	}
	data["counts"] = counts
	data["units"] = "nm"
}

func runDRC(ctx context.Context, board string, req obj) (obj, error) {
	engine, _ := req["engine"].(string)
	clearance, _ := req["clearance"].(string)
	if engine != "internal" && engine != "kicad" {
		return failure(2, "choose --engine internal or kicad"), nil
	}
	if engine == "kicad" && clearance != "" {
		return failure(2, "KiCad uses project rules. Omit --clearance."), nil
	}
	if clearance == "" {
		clearance = "0.2mm"
	}
	args := obj{"command": "snapshot"}
	if rev, ok := req["revision"]; ok {
		args["revision"] = rev
	}
	result, err := call(ctx, board, args)
	if err != nil || result["ok"] != true {
		return result, err
	}
	snap := result["data"].(obj)
	if snap["zoneFillRequired"] == true {
		blocked := failure(5, "Unfilled copper zones. Refill before DRC or export.")
		blocked["revision"] = result["revision"]
		blocked["data"] = obj{"coverage": obj{"complete": false, "refillRequired": true, "untested": []obj{{"id": "zones", "reason": "Refill required at the current revision"}}}}
		return blocked, nil
	}
	source := snap["source"].(string)
	var data obj
	if engine == "internal" {
		frame, _ := json.Marshal(obj{"apiVersion": "1", "command": "drcInternal", "source": source, "clearance": clearance})
		cmd := workerCommand(ctx, corePath())
		cmd.Stdin = bytes.NewReader(append(frame, '\n'))
		raw, err := cmd.Output()
		if err != nil {
			return nil, fmt.Errorf("internal DRC: %w", err)
		}
		var reply obj
		if err = json.Unmarshal(raw, &reply); err != nil {
			return nil, err
		}
		if reply["ok"] != true {
			reply["revision"] = result["revision"]
			return reply, nil
		}
		data = reply["data"].(obj)
	} else {
		data, err = kiCadDRC(ctx, args["board"].(string), source)
		if err != nil {
			return nil, err
		}
	}
	summarizeDRC(data)
	data["boardId"] = snap["boardId"]
	data["dirty"] = snap["dirty"]
	data["fullDrc"] = engine == "kicad"
	if engine == "kicad" {
		data["coverage"] = obj{"complete": true, "scope": "KiCad project DRC", "engine": "kicad"}
	}
	latest, err := call(ctx, board, obj{"command": "inspect", "since": result["revision"], "dirty": snap["dirty"]})
	if err != nil || latest["ok"] != true {
		return latest, err
	}
	data["stale"] = latest["revision"] != result["revision"]
	result["data"] = data
	return result, nil
}
