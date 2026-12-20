package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
)

var exportCommands = map[string][]string{
	"gerber": {"gerbers", "--layers", "--no-protel-ext"},
	"drill":  {"drill", "--format", "--excellon-units", "--excellon-separate-th"},
	"step":   {"step", "--board-only", "--cut-vias-in-body"},
}

func supportsExport(ctx context.Context, cli, kind string) bool {
	spec := exportCommands[kind]
	help, err := workerCommand(ctx, cli, "pcb", "export", spec[0], "--help", "probe.kicad_pcb").CombinedOutput()
	if err != nil || !bytes.Contains(help, []byte("--output")) {
		return false
	}
	for _, option := range spec[1:] {
		if !bytes.Contains(help, []byte(option)) {
			return false
		}
	}
	return true
}

func probeExports(ctx context.Context, info obj) obj {
	result := obj{}
	path, _ := info["path"].(string)
	version, _ := info["version"].(string)
	for kind := range exportCommands {
		result[kind] = strings.HasPrefix(version, "9.") && supportsExport(ctx, path, kind)
	}
	return result
}

func (p projectCopy) plot(ctx context.Context, cli, kind, dir string, layers []string) (string, error) {
	args := []string{"pcb", "export", exportCommands[kind][0], "--output"}
	base := strings.TrimSuffix(filepath.Base(p.path), filepath.Ext(p.path))
	switch kind {
	case "gerber":
		args = append(args, dir+string(os.PathSeparator), "--no-protel-ext", "--layers", strings.Join(layers, ","))
	case "drill":
		args = append(args, dir+string(os.PathSeparator), "--format", "excellon", "--excellon-units", "mm", "--excellon-separate-th")
	case "step":
		args = append(args, filepath.Join(dir, base+".step"), "--board-only", "--cut-vias-in-body")
	}
	cmd := workerCommand(ctx, cli, append(args, p.path)...)
	cmd.Dir = filepath.Dir(p.path)
	log, err := cmd.CombinedOutput()
	if err != nil {
		return "", fmt.Errorf("KiCad %s failed (%v) %.600s", kind, err, log)
	}
	return strings.TrimSpace(strings.ReplaceAll(string(log), dir+string(os.PathSeparator), "")), nil
}

// KiCad may return success after skipping a disabled layer. Cross-check
// each plot with the job file as well as the snapshot's enabled layers.
func checkJob(raw []byte, layers []string, base string) bool {
	var job struct {
		FilesAttributes []struct{ Path, FileFunction string }
	}
	if json.Unmarshal(raw, &job) != nil || len(job.FilesAttributes) != len(layers) {
		return false
	}
	paths := map[string]bool{}
	for _, f := range job.FilesAttributes {
		if f.FileFunction == "" || paths[f.Path] {
			return false
		}
		paths[f.Path] = true
	}
	for _, l := range layers {
		if !paths[gerberName(base, l)] {
			return false
		}
	}
	return true
}

func gerberName(base, layer string) string {
	return base + "-" + strings.ReplaceAll(layer, ".", "_") + ".gbr"
}

func verifyFiles(dir, base string, formats, layers []string, withDRC bool) ([]obj, error) {
	required := map[string]string{}
	if slices.Contains(formats, "gerber") {
		required[base+"-job.gbrjob"] = "job"
		for _, l := range layers {
			required[gerberName(base, l)] = "gerber"
		}
	}
	if slices.Contains(formats, "drill") {
		required[base+"-PTH.drl"] = "drill"
		required[base+"-NPTH.drl"] = "drill"
	}
	if slices.Contains(formats, "step") {
		required[base+".step"] = "step"
	}
	if withDRC {
		required["drc.json"] = "drc"
	}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	files := []obj{}
	for _, entry := range entries {
		name := entry.Name()
		kind := required[name]
		// Blind/buried via pairs generate additional drill files.
		if kind == "" && slices.Contains(formats, "drill") && strings.HasPrefix(name, base+"-") && strings.HasSuffix(name, ".drl") {
			kind = "drill"
		}
		stat, err := entry.Info()
		if err != nil || !stat.Mode().IsRegular() || stat.Size() == 0 || stat.Size() > 256<<20 || kind == "" {
			return nil, fmt.Errorf("unexpected, empty or oversized export %q", name)
		}
		raw, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			return nil, err
		}
		text := bytes.TrimSpace(raw)
		has := func(s string) bool { return bytes.Contains(text, []byte(s)) }
		ends := func(s string) bool { return bytes.HasSuffix(text, []byte(s)) }
		valid := false
		switch kind {
		case "job":
			valid = checkJob(raw, layers, base)
		case "gerber":
			valid = has("%TF.FileFunction,") && has("%MOMM*%") && ends("M02*")
			if name == gerberName(base, "Edge.Cuts") {
				valid = valid && has("Profile") && has("D01*")
			}
		case "drill":
			valid = bytes.HasPrefix(text, []byte("M48")) && has("METRIC") && ends("M30")
		case "step":
			valid = bytes.HasPrefix(text, []byte("ISO-10303-21;")) && has("DATA;") && (has("MANIFOLD_SOLID_BREP") || has("BREP_WITH_VOIDS")) && ends("END-ISO-10303-21;")
		case "drc":
			valid = json.Valid(raw) // already decoded by projectCopy.drc
		}
		if !valid {
			return nil, fmt.Errorf("incomplete or invalid KiCad output %q", name)
		}
		delete(required, name)
		files = append(files, obj{"name": name, "kind": kind, "bytes": len(raw), "sha256": fmt.Sprintf("%x", sha256.Sum256(raw))})
	}
	for name := range required {
		return nil, fmt.Errorf("KiCad did not generate %q", name)
	}
	return files, nil
}

func runExport(ctx context.Context, board string, req obj) (obj, error) {
	format, _ := req["format"].(string)
	output, _ := req["output"].(string)
	withDRC, _ := req["drc"].(bool)
	if strings.TrimSpace(output) == "" {
		return failure(2, "choose a new output directory"), nil
	}
	formats := []string{}
	for _, kind := range strings.Split(format, ",") {
		if _, ok := exportCommands[kind]; !ok || slices.Contains(formats, kind) {
			return failure(2, "choose distinct formats from gerber,drill,step"), nil
		}
		formats = append(formats, kind)
	}
	dest, err := filepath.Abs(output)
	if err != nil {
		return nil, err
	}
	if _, err = os.Lstat(dest); err == nil {
		return failure(4, "output already exists. Choose a new folder."), nil
	}
	if !os.IsNotExist(err) {
		return nil, err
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
		return failure(5, "Unfilled copper zones. Refill before DRC or export."), nil
	}
	source := snap["source"].(string)
	layers := []string{}
	warnings := []string{}
	if slices.Contains(formats, "gerber") {
		for _, l := range snap["gerberLayers"].([]any) {
			layers = append(layers, l.(string))
		}
		for _, l := range []string{"F.Cu", "B.Cu", "Edge.Cuts"} {
			if !slices.Contains(layers, l) {
				return failure(5, "missing required Gerber layer "+l), nil
			}
		}
		for _, l := range []string{"F.Mask", "B.Mask"} {
			if !slices.Contains(layers, l) {
				warnings = append(warnings, l+" is disabled. No plot for this layer.")
			}
		}
		if snap["zones"] != 0.0 {
			warnings = append(warnings, "Uses existing zone fills. Refill and check zones in KiCad before fabrication.")
		}
	}
	info := findKiCad(ctx)
	if info["reason"] != nil {
		return nil, errors.New(info["reason"].(string))
	}
	cli := info["path"].(string)
	for _, kind := range formats {
		if !supportsExport(ctx, cli, kind) {
			return nil, fmt.Errorf("KiCad 9 lacks required %s options", kind)
		}
	}
	if withDRC && probeKiCad(ctx)["drc"] != true {
		return nil, errors.New("KiCad 9 DRC report unavailable")
	}
	// Work next to the destination for a single non-replacing rename.
	// The source copy is private and never published with manufacturing data.
	tmp, err := os.MkdirTemp(filepath.Dir(dest), ".pcb-export-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	dir := filepath.Join(tmp, "files")
	if err = os.Mkdir(dir, 0700); err != nil {
		return nil, err
	}
	project, err := copyProject(tmp, args["board"].(string), source)
	if err != nil {
		return nil, err
	}
	name := filepath.Base(project.path)
	base := strings.TrimSuffix(name, filepath.Ext(name))
	data := obj{"apiVersion": "1", "revision": result["revision"], "board": name, "boardId": snap["boardId"], "dirty": snap["dirty"],
		"sourceSha256": fmt.Sprintf("%x", sha256.Sum256([]byte(source))), "kicadVersion": info["version"], "ruleFiles": project.rules, "ruleDigest": project.digest,
		"formats": formats, "gerberLayers": layers, "stepBoardOnly": slices.Contains(formats, "step"), "drc": nil}
	var review obj
	if withDRC {
		report, err := project.drc(ctx, cli, filepath.Join(dir, "drc.json"))
		if err != nil {
			return nil, err
		}
		summarizeDRC(report)
		data["drc"] = report["counts"]
		review = report
		if len(report["findings"].([]any)) > 0 {
			warnings = append(warnings, fmt.Sprintf("KiCad DRC reported %d findings. Review drc.json.", len(report["findings"].([]any))))
		}
	} else {
		warnings = append(warnings, "KiCad DRC was not run for this export.")
	}
	logs := obj{}
	for _, kind := range formats {
		log, err := project.plot(ctx, cli, kind, dir, layers)
		if err != nil {
			return nil, err
		}
		logs[kind] = log
	}
	files, err := verifyFiles(dir, base, formats, layers, withDRC)
	if err != nil {
		return nil, err
	}
	latest, err := call(ctx, board, obj{"command": "snapshot"})
	if err != nil || latest["ok"] != true {
		return latest, err
	}
	stale := latest["revision"] != result["revision"]
	if stale {
		warnings = append(warnings, "Board changed during export. Files reflect the earlier revision.")
	}
	data["stale"], data["files"], data["warnings"] = stale, files, warnings
	raw, err := json.MarshalIndent(data, "", "  ")
	if err != nil {
		return nil, err
	}
	if err = os.WriteFile(filepath.Join(dir, "manifest.json"), append(raw, '\n'), 0600); err != nil {
		return nil, err
	}
	if err = ctx.Err(); err != nil {
		return nil, err
	}
	if err = publishDir(dir, dest); err != nil {
		return nil, err
	}
	data["output"], data["logs"] = dest, logs
	if req["review"] == true && review != nil {
		review["stale"], review["dirty"], review["fullDrc"], review["boardId"] = stale, snap["dirty"], true, snap["boardId"]
		data["review"] = review
	}
	result["data"] = data
	return result, nil
}
