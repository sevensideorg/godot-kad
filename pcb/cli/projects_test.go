package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
)

func TestProject(t *testing.T) {
	exe := os.Getenv("PCB_CLI")
	if exe == "" {
		t.Skip("set PCB_CLI")
	}
	run := func(want int, args ...string) obj {
		t.Helper()
		cmd := exec.Command(exe, append(args, "--json", "--non-interactive")...)
		out, err := cmd.Output()
		var response obj
		if json.Unmarshal(out, &response) != nil || cmd.ProcessState.ExitCode() != want || response["ok"] != (want == 0) {
			t.Fatalf("%v: wanted %d, got %v %.400s", args, want, err, out)
		}
		if want != 0 {
			return nil
		}
		return response["data"].(obj)
	}
	dir := t.TempDir()
	for _, name := range []string{"", ".", "..", "NUL", "aux.test", "trailing.", "A/B", "a\\b", "C:tmp", "bad\nline", "X*"} {
		run(2, "new", "--directory", dir, "--name", name)
	}
	for _, width := range []string{"-1mm", "0mm", "5", "1e3mm", "10.0000001mm", "2147.483648mm", "1mm)"} {
		run(2, "new", "--directory", dir, "--name", "Invalid", "--width", width)
	}
	for _, n := range []string{"1", "3", "10"} {
		run(2, "new", "--directory", dir, "--name", "Invalid", "--layers", n)
	}
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) != 0 {
		t.Fatal("invalid request created a file")
	}
	for _, n := range []int{4, 6, 8} {
		count := strconv.Itoa(n)
		result := run(0, "new", "--directory", dir, "--name", "L"+count, "--layers", count)
		data := run(0, "inspect", "--board", result["board"].(string))
		stack := data["stackup"].(obj)
		if len(stack["layers"].([]any)) != n || stack["editable"] != true || len(data["gerberLayers"].([]any)) != n+7 {
			t.Fatal(stack)
		}
	}
	name := "試作 01"
	args := []string{"new", "--directory", dir, "--name", name, "--width", "65.250001mm", "--height", "35mm", "--thickness", "1.2mm"}
	result := run(0, args...)
	board := filepath.Join(dir, name, name+".kicad_pcb")
	pro := filepath.Join(dir, name, name+".kicad_pro")
	if result["board"] != board || result["project"] != pro {
		t.Fatal(result)
	}
	read := func(path string) []byte {
		t.Helper()
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatal(err)
		}
		return data
	}
	pcb, settings := read(board), read(pro)
	var project obj
	if json.Unmarshal(settings, &project) != nil || project["meta"].(obj)["filename"] != name+".kicad_pro" {
		t.Fatal("invalid project metadata")
	}
	run(4, args...)
	if !bytes.Equal(read(board), pcb) || !bytes.Equal(read(pro), settings) {
		t.Fatal("existing project overwritten")
	}
	data := run(0, "inspect", "--board", pro)
	viaBoard := run(0, "inspect", "--board", board)
	if data["boardId"] != viaBoard["boardId"] || data["dirty"] != false || len(data["footprints"].([]any)) != 0 || len(data["segments"].([]any)) != 0 || len(data["vias"].([]any)) != 0 || len(data["nets"].([]any)) != 1 {
		t.Fatal("wrong initial board state")
	}
	point := data["mechanical"].(obj)["outline"].(obj)["points"].([]any)[2].([]any)
	if point[0] != "65250001" || point[1] != "35000000" || data["preview3D"].(obj)["thickness"] != "1200000" || data["routingEnabled"] != true || len(data["gerberLayers"].([]any)) != 9 {
		t.Fatal("dimensions or layers")
	}
	if run(0, "doctor")["kicadCli"].(obj)["drc"] == true {
		report := run(0, "drc", "--engine", "kicad", "--board", pro)
		if len(report["findings"].([]any)) != 0 || len(report["ruleFiles"].([]any)) != 1 {
			t.Fatal("empty project DRC")
		}
	}
	other := run(0, "new", "--directory", dir, "--name", "Other")
	defaults := run(0, "inspect", "--board", other["project"].(string))
	if data["outline"].([]any)[0].(obj)["id"] == defaults["outline"].([]any)[0].(obj)["id"] || defaults["preview3D"].(obj)["thickness"] != "1600000" {
		t.Fatal("project identity or default thickness")
	}
	invalid := filepath.Join(dir, "missing.kicad_pro")
	for _, data := range []string{"{", "{}"} {
		if err := os.WriteFile(invalid, []byte(data), 0600); err != nil {
			t.Fatal(err)
		}
		run(3, "inspect", "--board", invalid)
	}
}
