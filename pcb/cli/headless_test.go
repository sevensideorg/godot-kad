package main

import (
	"bytes"
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"testing"
	"time"
)

// Exercise the installed CLI/core pair, not source-tree helpers or a GUI.
func TestHeadlessDesign(t *testing.T) {
	if runtime.GOOS != "linux" || os.Getenv("PCB_CLI") == "" {
		t.Skip("Linux CLI/core required")
	}
	root, err := os.MkdirTemp("", "pcb-cloud-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(root) })
	bin := filepath.Join(root, "bin")
	if err := os.Mkdir(bin, 0700); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"pcb", "pcb-core"} {
		data, err := os.ReadFile(filepath.Join(filepath.Dir(os.Getenv("PCB_CLI")), name))
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(bin, name), data, 0700); err != nil {
			t.Fatal(err)
		}
	}
	exe, state := filepath.Join(bin, "pcb"), filepath.Join(root, "state")
	t.Setenv("PCB_STATE_DIR", state)
	env := []string{"PATH=" + bin, "PCB_STATE_DIR=" + state, "LD_LIBRARY_PATH=" + os.Getenv("LD_LIBRARY_PATH")}
	var broker *exec.Cmd
	stop := func() {
		if broker != nil {
			broker.Process.Kill()
			broker.Wait()
			broker = nil
		}
	}
	t.Cleanup(stop)
	start := func() {
		t.Helper()
		broker = exec.Command(exe, "serve")
		broker.Env = env
		if err := broker.Start(); err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		for ctx.Err() == nil {
			if c, err := ready(ctx, state); err == nil {
				c.Close()
				return
			}
			time.Sleep(10 * time.Millisecond)
		}
		t.Fatal("isolated broker did not start")
	}
	start()
	board := ""
	runCode := func(want int, input any, args ...string) obj {
		t.Helper()
		if board != "" {
			args = append(args, "--board", board)
		}
		args = append(args, "--json", "--non-interactive")
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		cmd := exec.CommandContext(ctx, exe, args...)
		cmd.Env = env
		if input != nil {
			raw, _ := json.Marshal(input)
			cmd.Stdin = bytes.NewReader(raw)
		}
		out, err := cmd.CombinedOutput()
		var result obj
		if json.Unmarshal(out, &result) != nil || cmd.ProcessState == nil || cmd.ProcessState.ExitCode() != want || result["ok"] != (want == 0) {
			t.Fatalf("%v: %v %s", args, err, out)
		}
		return result
	}
	run := func(input any, args ...string) obj { t.Helper(); return runCode(0, input, args...) }
	doctor := run(nil, "doctor")["data"].(obj)
	if doctor["rendererFound"] != false || doctor["fullDrc"] != false {
		t.Fatal("external tools unexpectedly available", doctor)
	}
	if doctor["stateDirectory"] != state || doctor["kicadCli"].(obj)["exports"].(obj)["bom"] != true {
		t.Fatal("incorrect CLI-only capabilities", doctor)
	}
	board = run(nil, "new", "--directory", root, "--name", "Indicator", "--width", "30mm", "--height", "20mm")["data"].(obj)["board"].(string)
	rev := 0
	edit := func(ops ...obj) {
		t.Helper()
		plan := run(obj{"baseRevision": rev, "operations": ops}, "plan", "--input", "-")["data"].(obj)["plan"]
		run(plan, "diff", "--input", "-")
		result := run(plan, "apply", "--input", "-")
		rev++
		if int(result["revision"].(float64)) != rev {
			t.Fatal("wrong revision")
		}
	}
	edit(
		obj{"op": "addFootprint", "model": "Connector 2", "package": "Starter:J_PinHeader_1x02", "ref": "J1", "value": "5V IN", "position": []string{"6mm", "10mm"}, "symbol": []string{"38.1mm", "50.8mm"}},
		obj{"op": "addFootprint", "model": "Resistor", "package": "Starter:R_0805", "ref": "R1", "value": "1k", "position": []string{"15mm", "10mm"}, "symbol": []string{"88.9mm", "50.8mm"}},
		obj{"op": "addFootprint", "model": "LED", "package": "Starter:D_LED_0805", "ref": "D1", "value": "Red LED", "position": []string{"24mm", "10mm"}, "symbol": []string{"139.7mm", "50.8mm"}})
	pins := map[string]any{}
	var led any
	for _, raw := range run(nil, "schematic")["data"].(obj)["symbols"].([]any) {
		s := raw.(obj)
		if s["ref"] == "D1" {
			led = s["id"]
		}
		for _, raw := range s["pins"].([]any) {
			p := raw.(obj)
			pins[s["ref"].(string)+"."+p["number"].(string)] = p["pads"].([]any)[0]
		}
	}
	ops := []obj{}
	for _, net := range [][]string{{"1", "+5V", "J1.2", "R1.1"}, {"2", "LED_A", "R1.2", "D1.2"}, {"3", "GND", "D1.1", "J1.1"}} {
		ops = append(ops, obj{"op": "addNet", "id": net[0], "name": net[1]})
		for _, pin := range net[2:] {
			ops = append(ops, obj{"op": "assignPadNet", "id": pins[pin], "net": net[0]})
		}
	}
	edit(ops...)
	edit(obj{"op": "rotate", "id": led, "degrees": "180"})
	intent := obj{"nets": obj{"+5V": []string{"J1.2", "R1.1"}, "LED_A": []string{"R1.2", "D1.2"}, "GND": []string{"D1.1", "J1.1"}}, "values": obj{"R1": "1k"}}
	verify := func() {
		t.Helper()
		if run(intent, "verify", "--input", "-")["data"].(obj)["matches"] != true {
			t.Fatal("intent mismatch")
		}
	}
	verify()
	ops = nil
	for _, leg := range [][]string{{"1", "7.27mm", "10mm", "14.05mm", "10mm"}, {"2", "15.95mm", "10mm", "23.05mm", "10mm"}, {"3", "4.73mm", "10mm", "4.73mm", "15mm"}, {"3", "4.73mm", "15mm", "24.95mm", "15mm"}, {"3", "24.95mm", "15mm", "24.95mm", "10mm"}} {
		ops = append(ops, obj{"op": "addTrack", "net": leg[0], "layer": "F.Cu", "start": leg[1:3], "end": leg[3:5], "width": "0.25mm"})
	}
	edit(ops...)
	if len(run(nil, "drc", "--engine", "internal")["data"].(obj)["findings"].([]any)) != 0 {
		t.Fatal("LED routing failed DRC")
	}
	// Recover committed but unsaved transactions after the processes exit.
	stop()
	start()
	verify()
	if run(nil, "inspect")["data"].(obj)["dirty"] != true {
		t.Fatal("unsaved checkpoint lost")
	}
	run(nil, "save", "--revision", strconv.Itoa(rev))
	before, err := os.ReadFile(board)
	if err != nil {
		t.Fatal(err)
	}
	bom := run(nil, "export", "--format", "bom", "--revision", strconv.Itoa(rev), "--output", filepath.Join(root, "bom"))["data"].(obj)
	if bom["kicadVersion"] != nil || bom["drc"] != nil || len(bom["warnings"].([]any)) == 0 {
		t.Fatal("BOM implies an external check", bom)
	}
	for _, format := range []string{"gerber", "bom"} {
		out := filepath.Join(root, "unavailable-"+format)
		args := []string{"export", "--format", format, "--revision", strconv.Itoa(rev), "--output", out}
		if format == "bom" {
			args = append(args, "--drc")
		}
		runCode(3, nil, args...)
		if _, err := os.Stat(out); !os.IsNotExist(err) {
			t.Fatal("missing external check published output")
		}
	}
	stop()
	start()
	verify()
	if run(nil, "status")["data"].(obj)["dirty"] != false {
		t.Fatal("unexpected lightweight saved state")
	}
	if run(nil, "get", "R1")["data"].(obj)["item"].(obj)["ref"] != "R1" {
		t.Fatal("headless exact get failed")
	}
	for _, view := range []string{"pcb", "schematic"} {
		for _, ext := range []string{"png", "svg"} {
			out := filepath.Join(root, view+"."+ext)
			meta := run(nil, "render", "--view", view, "--output", out, "--revision", strconv.Itoa(rev))["data"].(obj)
			if meta["backend"] != "software" {
				t.Fatal("cloud render used external backend", meta)
			}
			if ext == "png" {
				readRenderPNG(t, out)
			}
		}
	}
	if run(nil, "inspect")["data"].(obj)["dirty"] != false {
		t.Fatal("saved state lost")
	}
	shot := run(nil, "shot", "--revision", strconv.Itoa(rev))
	imagePath := shot["data"].(obj)["path"].(string)
	t.Cleanup(func() { os.RemoveAll(filepath.Dir(imagePath)) })
	readRenderPNG(t, imagePath)
	if shot["revision"] != float64(rev) || len(shot["data"].(obj)) != 3 {
		t.Fatal("unexpected quick capture", shot)
	}
	after, err := os.ReadFile(board)
	if err != nil || !bytes.Equal(before, after) {
		t.Fatal("reopening changed board")
	}
}
