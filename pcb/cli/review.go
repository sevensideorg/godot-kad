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

//go:embed review.py
var reviewScript string

func runReview(ctx context.Context, board string, req obj) (obj, error) {
	cmd := "inspect"
	if req["command"] == "plots" {
		cmd = "snapshot"
	}
	query := obj{"command": cmd}
	result, err := call(ctx, board, query)
	if err != nil || result["ok"] != true {
		return result, err
	}
	if rev, ok := req["revision"]; ok && fmt.Sprint(rev) != fmt.Sprint(result["revision"]) {
		return failure(4, "Board changed. Inspect again."), nil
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
		payload["parts"] = snap["footprints"]
		payload["thickness"] = snap["preview3D"].(obj)["thickness"]
	}
	python := os.Getenv("PCB_REVIEW_PYTHON")
	if python == "" {
		python = "python3"
		if runtime.GOOS == "windows" {
			python = "python"
		}
	}
	worker := workerCommand(ctx, python, "-I", "-c", reviewScript)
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
	if message, failed := review["error"].(string); failed {
		return failure(5, message), nil
	}
	latest, err := call(ctx, board, obj{"command": "inspect", "since": result["revision"], "dirty": snap["dirty"]})
	if err != nil || latest["ok"] != true {
		return latest, err
	}
	if latest["revision"] != result["revision"] {
		return failure(4, "Board changed during review. Run again."), nil
	}
	result["data"] = review
	return result, nil
}
