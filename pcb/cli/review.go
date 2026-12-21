package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

//go:embed asset.py
var assetScript string

//go:embed review.py
var reviewScript string

func readRevision(ctx context.Context, board string, query obj, revision any) (obj, error) {
	result, err := call(ctx, board, query)
	if err != nil || result["ok"] != true {
		return result, err
	}
	if revision != nil && fmt.Sprint(revision) != fmt.Sprint(result["revision"]) {
		return failure(4, "Board changed. Inspect again."), nil
	}
	return result, nil
}

// Long-running readers must discard results if the board changed.
func checkRevision(ctx context.Context, board string, result obj) (obj, error) {
	latest, err := call(ctx, board, obj{"command": "inspect", "since": result["revision"], "dirty": result["data"].(obj)["dirty"]})
	if err != nil || latest["ok"] != true {
		return latest, err
	}
	if latest["revision"] != result["revision"] {
		return failure(4, "Board changed during review. Run again."), nil
	}
	return nil, nil
}

func runReview(ctx context.Context, board string, req obj) (obj, error) {
	cmd := "inspect"
	if req["command"] == "plots" {
		cmd = "snapshot"
	}
	query := obj{"command": cmd}
	result, err := readRevision(ctx, board, query, req["revision"])
	if err != nil || result["ok"] != true {
		return result, err
	}
	snap := result["data"].(obj)
	path := query["board"].(string)
	payload := obj{"board": path, "directory": req["directory"]}
	if cmd == "snapshot" {
		if dir, _ := req["directory"].(string); dir == "" {
			return failure(2, "Choose a fabrication folder"), nil
		}
		source := snap["source"].(string)
		dir, err := os.MkdirTemp("", "pcb-check-*")
		if err != nil {
			return nil, err
		}
		defer os.RemoveAll(dir)
		project, err := copyProject(dir, path, source)
		if err != nil {
			return nil, err
		}
		var layers []string
		for _, layer := range snap["gerberLayers"].([]any) {
			layers = append(layers, layer.(string))
		}
		payload["copper"] = copperFunctions(layers, strings.TrimSuffix(filepath.Base(path), filepath.Ext(path)))
		payload["expected"] = obj{"boardId": snap["boardId"], "sourceSha256": fmt.Sprintf("%x", sha256.Sum256([]byte(source))), "ruleDigest": project.digest, "gerberLayers": snap["gerberLayers"], "revision": result["revision"]}
	} else {
		resolveParts(path, snap, true)
		payload["parts"] = snap["footprints"]
		payload["thickness"] = snap["preview3D"].(obj)["thickness"]
	}
	review, err := geometryWorker(ctx, payload)
	if err != nil {
		return nil, err
	}
	if message, failed := review["error"].(string); failed {
		return failure(5, message), nil
	}
	if latest, err := checkRevision(ctx, board, result); err != nil || latest != nil {
		return latest, err
	}
	result["data"] = review
	return result, nil
}

func geometryWorker(ctx context.Context, payload obj) (obj, error) {
	python := os.Getenv("PCB_REVIEW_PYTHON")
	if python == "" {
		python = "python3"
		if runtime.GOOS == "windows" {
			python = "python"
		}
	}
	worker := workerCommand(ctx, python, "-I", "-c", assetScript+"\n"+reviewScript)
	input, err := json.Marshal(payload)
	if err != nil {
		return nil, err
	}
	worker.Stdin = bytes.NewReader(input)
	pipe, err := worker.StdoutPipe()
	if err != nil {
		return nil, err
	}
	if err = worker.Start(); err != nil {
		return nil, fmt.Errorf("configure PCB_REVIEW_PYTHON: %w", err)
	}
	raw, err := io.ReadAll(io.LimitReader(pipe, maxFrame))
	if err != nil || len(raw) >= maxFrame {
		worker.Process.Kill()
		worker.Wait()
		return nil, errors.New("review exceeds 64 MiB")
	}
	if err = worker.Wait(); err != nil {
		return nil, fmt.Errorf("review worker: %w", err)
	}
	var review obj
	if err = json.Unmarshal(raw, &review); err != nil {
		return nil, err
	}
	return review, nil
}
