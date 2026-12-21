package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image/png"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
)

var renderViews = []string{"pcb", "schematic", "3d", "part"}

// Prefer the matching installed player. Source builds keep pcb in pcb/out.
func renderer() (string, []string, error) {
	dir := filepath.Dir(corePath())
	player := "PCB Studio.exe"
	if runtime.GOOS == "linux" {
		player = "PCB Studio.x86_64"
		if runtime.GOARCH == "arm64" {
			player = "PCB Studio.arm64"
		}
	}
	if path, err := exec.LookPath(filepath.Join(dir, player)); err == nil {
		return path, nil, nil
	}
	project := filepath.Join(filepath.Dir(dir), "desktop")
	if _, err := os.Stat(filepath.Join(project, "project.godot")); err != nil {
		return "", nil, errors.New("PCB Studio renderer missing beside pcb")
	}
	godot := os.Getenv("PCB_GODOT")
	if godot == "" {
		godot = "godot"
	}
	path, err := exec.LookPath(godot)
	return path, []string{"--path", project}, err
}

func render(ctx context.Context, board string, revision any, view, focus, angle, sheet, output, asset string) (obj, error) {
	if !strings.EqualFold(filepath.Ext(output), ".png") || !slices.Contains(renderViews, view) {
		return failure(2, "expected pcb, schematic, part or 3d and a new .png output"), nil
	}
	spatial := view == "3d" || view == "part"
	if asset != "" && view != "part" || view == "part" && ((board != "") != (focus != "")) || board == "" && revision != nil {
		return failure(2, "part needs a standalone --asset or --board with --focus"), nil
	}
	if sheet != "" && view != "schematic" || angle != "" && (!spatial || !slices.Contains([]string{"iso", "top", "bottom", "front", "back", "left", "right"}, angle)) {
		return failure(2, "invalid sheet or angle for view"), nil
	}
	if spatial && angle == "" {
		angle = "iso"
	}
	path, err := filepath.Abs(output)
	if err != nil {
		return nil, err
	}
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		return failure(4, "output must be a new file"), nil
	}
	result := obj{"apiVersion": "1", "revision": nil, "ok": true, "errors": []obj{}, "data": obj{"dirty": false, "footprints": []any{}}}
	if board != "" {
		result, err = readRevision(ctx, board, obj{"command": "inspect"}, revision)
		if err != nil || result["ok"] != true {
			return result, err
		}
	}
	data := result["data"].(obj)
	parts := data["footprints"].([]any)
	if view == "schematic" {
		circuit := data["circuit"].(obj)
		if sheet != "" && circuit["sheets"].(obj)[sheet] == nil {
			return failure(2, "unknown sheet UUID"), nil
		}
		parts = circuit["symbols"].([]any)
	}
	var selected obj
	if focus != "" {
		var matchedSheet string
		ids := []string{}
		for _, raw := range parts {
			part := raw.(obj)
			if (part["ref"] == focus || part["id"] == focus) && (sheet == "" || part["sheet"] == sheet) {
				ids = append(ids, part["id"].(string))
				selected = part
				matchedSheet, _ = part["sheet"].(string)
			}
		}
		if len(ids) != 1 {
			res := failure(2, "focus requires exactly one component reference or UUID in this view")
			res["data"], res["revision"] = obj{"candidates": ids}, result["revision"]
			return res, nil
		}
		focus, sheet = ids[0], matchedSheet
	}
	tmp, err := os.MkdirTemp(filepath.Dir(path), ".pcb-render-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	delete(data, "history")
	job := obj{"board": data, "revision": result["revision"], "view": view, "focus": focus, "angle": angle, "sheet": sheet}
	if spatial {
		if view == "part" {
			if selected == nil {
				selected = obj{"ref": "", "package": "", "pads": []any{}, "position": []string{"0", "0"}, "angle": "0", "layer": "F.Cu"}
			}
			if asset != "" {
				if filepath.Base(asset) != "part.json" {
					return failure(2, "expected part.json"), nil
				}
				a, issue := loadPart(filepath.Dir(asset))
				if issue != nil {
					return failure(5, issue.Error()), nil
				}
				mesh, issue := a.mesh()
				if issue != nil {
					return failure(5, issue.Error()), nil
				}
				if board != "" {
					want := partCatalog(board).requests[selected["ref"].(string)]
					if reason := a.Spec.mismatch(want, selected, sites(selected)); reason != "" {
						job["warnings"] = []string{reason}
					}
				}
				selected["mesh"] = mesh
				selected["visual"] = obj{"asset": a.Spec.ID + "/" + a.Spec.Version, "solid": a.Solid, "status": "preview"}
			} else {
				data["footprints"] = []any{selected}
				job["warnings"] = resolveView(ctx, board, data, true)["warnings"]
			}
			job["part"] = selected
			partBoard := obj{"assetMeshes": data["assetMeshes"], "geometryProfiles": obj{}}
			if profiles, ok := data["geometryProfiles"]; ok && profiles != nil {
				partBoard["geometryProfiles"] = profiles
			}
			job["board"] = partBoard
		} else {
			report := resolveView(ctx, board, data, true)
			job["counts"], job["warnings"] = report["counts"], report["warnings"]
		}
	}
	meta, err := renderWorker(ctx, tmp, job)
	if err != nil {
		return nil, err
	}
	if msg, ok := meta["error"].(string); ok {
		return failure(5, msg), nil
	}
	file := filepath.Join(tmp, "image.png")
	f, err := os.Open(file)
	if err != nil {
		return nil, err
	}
	cfg, err := png.DecodeConfig(f)
	f.Close()
	if err != nil {
		return nil, err
	}
	if board != "" {
		if latest, err := checkRevision(ctx, board, result); err != nil || latest != nil {
			return latest, err
		}
	}
	if err = publishDir(file, path); err != nil {
		return nil, err
	}
	meta["path"], meta["width"], meta["height"] = path, cfg.Width, cfg.Height
	meta["view"], meta["focus"], meta["dirty"] = view, focus, data["dirty"]
	result["data"] = meta
	return result, nil
}

// Only the immutable snapshot enters Godot. Never give it the board path.
func renderWorker(ctx context.Context, tmp string, job obj) (obj, error) {
	exe, args, err := renderer()
	if err != nil {
		return nil, err
	}
	raw, err := json.Marshal(job)
	if err != nil {
		return nil, err
	}
	if err = os.WriteFile(filepath.Join(tmp, "input.json"), raw, 0600); err != nil {
		return nil, err
	}
	logPath := filepath.Join(tmp, "worker.log")
	args = append(args, "--audio-driver", "Dummy", "--position", "-32000,-32000", "--log-file", logPath, "--", "--pcb-render", tmp)
	cmd := workerCommand(ctx, exe, args...)
	if err = cmd.Run(); err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errors.New("render failed. Check the Godot 4.8 player and display driver (Linux CI: Xvfb). Numerical checks remain available")
	}
	// Godot can exit successfully after a script error and leave a partial view.
	if log, _ := os.ReadFile(logPath); bytes.Contains(log, []byte("SCRIPT ERROR:")) {
		return nil, errors.New("Godot script error during render. Check the matching PCB Studio version")
	}
	meta, err := inputFile(filepath.Join(tmp, "result.json"))
	if err != nil {
		return nil, fmt.Errorf("render metadata: %w", err)
	}
	return meta, nil
}
