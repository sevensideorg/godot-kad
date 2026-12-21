package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
)

// KiCad 9 exposes ZONE_FILLER in pcbnew, but not through kicad-cli. Run it
// in an isolated interpreter on a disposable project copy. Only fill polygons
// identified by zone UUID are imported by the native session.
const fillScript = `
import sys, pcbnew
if not pcbnew.GetBuildVersion().startswith("9."):
    raise RuntimeError("KiCad 9 pcbnew is required")
board = pcbnew.LoadBoard(sys.argv[1])
if not board or not board.Zones():
    raise RuntimeError("No zones loaded")
board.BuildConnectivity()
if not pcbnew.ZONE_FILLER(board).Fill(board.Zones()):
    raise RuntimeError("Zone filling failed")
if not all(z.IsFilled() for z in board.Zones()):
    raise RuntimeError("Incomplete zone fill")
if not pcbnew.SaveBoard(sys.argv[2], board):
    raise RuntimeError("Could not write the temporary fill")
`

func zonePython() string {
	if override := os.Getenv("PCB_KICAD_PYTHON"); override != "" {
		if filepath.IsAbs(override) {
			return override
		}
		return ""
	}
	candidates := []string{"/usr/bin/python3", "python3"}
	if runtime.GOOS == "windows" {
		candidates = []string{"python.exe"}
		if root := os.Getenv("ProgramFiles"); filepath.IsAbs(root) {
			candidates = append([]string{filepath.Join(root, "KiCad", "9.0", "bin", "python.exe")}, candidates...)
		}
	}
	for _, name := range candidates {
		if path, err := exec.LookPath(name); err == nil {
			return path
		}
	}
	return ""
}

func runRefill(ctx context.Context, board string, req obj) (obj, error) {
	rev, ok := req["revision"]
	if !ok {
		return failure(2, "refill needs --revision"), nil
	}
	args := obj{"command": "snapshot", "revision": rev}
	result, err := call(ctx, board, args)
	if err != nil || result["ok"] != true {
		return result, err
	}
	snap := result["data"].(obj)
	if snap["zonesEnabled"] != true || snap["zones"] == 0.0 {
		return failure(5, "No supported zones to fill"), nil
	}
	python := zonePython()
	if python == "" {
		return failure(3, "Set PCB_KICAD_PYTHON to the absolute path of Python with KiCad 9 pcbnew"), nil
	}
	dir, err := os.MkdirTemp("", "pcb-fill-*")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(dir)
	project, err := copyProject(dir, args["board"].(string), snap["source"].(string))
	if err != nil {
		return nil, err
	}
	output := filepath.Join(dir, "result", "filled.kicad_pcb")
	if err = os.Mkdir(filepath.Dir(output), 0700); err != nil {
		return nil, err
	}
	cmd := workerCommand(ctx, python, "-I", "-c", fillScript, project.path, output)
	cmd.Dir = dir
	if log, err := cmd.CombinedOutput(); err != nil {
		if len(log) > 480 {
			log = log[len(log)-480:]
		}
		return nil, fmt.Errorf("KiCad 9 refill failed (%v). Check PCB_KICAD_PYTHON. %s", err, log)
	}
	stat, err := os.Stat(output)
	if err != nil || stat.Size() > maxFrame/2 {
		return failure(5, "Missing or oversized KiCad refill result"), nil
	}
	raw, err := os.ReadFile(output)
	if err != nil {
		return nil, err
	}
	// External project rules can change independently of the board revision.
	checkDir, err := os.MkdirTemp(dir, "current-")
	if err != nil {
		return nil, err
	}
	current, err := copyProject(checkDir, args["board"].(string), snap["source"].(string))
	if err != nil {
		return nil, err
	}
	if current.digest != project.digest {
		return failure(4, "Project rules changed during refill"), nil
	}
	var tx [16]byte
	if _, err = rand.Read(tx[:]); err != nil {
		return nil, err
	}
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return call(ctx, board, obj{"command": "commitRefill", "boardId": snap["boardId"], "revision": rev,
		"transaction": hex.EncodeToString(tx[:]), "source": string(raw), "autoTransaction": req["autoTransaction"]})
}
