package main

import (
	"bytes"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestIntent(t *testing.T) {
	part := func(ref, pin string) obj {
		return obj{"ref": ref, "value": "1k", "pins": []any{obj{"number": pin, "net": "1", "name": "A"}}}
	}
	check := func(intent obj) obj {
		return checkIntent(obj{"ok": true, "data": obj{"symbols": []any{part("J1", "1"), part("R1", "2")}}}, intent)
	}
	nets := obj{"A": []any{"R1.2", "J1.1"}}
	for _, bad := range []obj{
		{}, {"nets": nets, "other": true}, {"nets": nets, "values": nil},
		{"nets": obj{"A": []any{"R1"}}}, {"nets": obj{"A": []any{"J1.1"}, "B": []any{"J1.1"}}},
	} {
		if codeOf(check(bad)) != 2 {
			t.Fatal(bad)
		}
	}
	if check(obj{"nets": nets})["data"].(obj)["matches"] != true {
		t.Fatal("terminal order matters")
	}
	diff := check(obj{"nets": obj{"A": []any{"J1.1"}, "B": []any{"R1.2"}}, "values": obj{"R1": "1M"}})["data"].(obj)
	if diff["matches"] != false || len(diff["findings"].([]obj)) != 3 {
		t.Fatal(diff)
	}
}

func TestSnapshotRenderer(t *testing.T) {
	if os.Getenv("DISPLAY") == "" || os.Getenv("PCB_CLI") == "" {
		t.Skip("display and built CLI required")
	}
	if _, err := exec.LookPath("godot"); err != nil {
		t.Skip("Godot required")
	}
	board, before, run := boardFixture(t)
	dir := filepath.Dir(board)
	for _, view := range []string{"pcb", "schematic", "3d", "part"} {
		out := filepath.Join(dir, view+".png")
		r := run(0, nil, "render", "--backend", "godot", "--view", view, "--focus", "U1", "--revision", "0", "--output", out)["data"].(obj)
		if r["renderer"] != "godot-snapshot/1" || r["width"] != float64(1440) || r["height"] != float64(900) {
			t.Fatal("wrong snapshot host", r)
		}
		if view == "schematic" && r["schematic"].(obj)["minPinFontPx"].(float64) < 8 {
			t.Fatal("unreadable focused pins")
		}
	}
	if after, err := os.ReadFile(board); err != nil || !bytes.Equal(before, after) {
		t.Fatal("renderer edited board")
	}
	if r := run(0, nil, "inspect"); r["revision"] != float64(0) || r["data"].(obj)["dirty"] != false {
		t.Fatal("renderer changed state", r)
	}
}

func TestReadOnlyChecks(t *testing.T) {
	board, before, run := boardFixture(t)
	intent := obj{"nets": obj{"Missing": []string{"U1.1"}}}
	run(4, intent, "verify", "--revision", "1", "--input", "-")
	if run(0, intent, "verify", "--revision", "0", "--input", "-")["data"].(obj)["matches"] != false {
		t.Fatal("matched a missing net")
	}
	out := filepath.Join(filepath.Dir(board), "view.png")
	run(4, nil, "render", "--revision", "1", "--output", out)
	run(2, nil, "render", "--angle", "top", "--output", out)
	run(2, nil, "render", "--view", "schematic", "--sheet", "missing", "--output", out)
	res := run(2, nil, "render", "--focus", "missing", "--output", out)
	if len(res["data"].(obj)["candidates"].([]any)) != 0 {
		t.Fatal(res)
	}
	if _, err := os.Stat(out); !os.IsNotExist(err) {
		t.Fatal("failed render left an output")
	}
	if err := os.WriteFile(out, before, 0600); err != nil {
		t.Fatal(err)
	}
	run(4, nil, "render", "--output", out)
	for _, path := range []string{board, out} {
		if after, err := os.ReadFile(path); err != nil || !bytes.Equal(before, after) {
			t.Fatal("unexpected write", path)
		}
	}
}

func TestQuickShot(t *testing.T) {
	board, before, run := boardFixture(t)
	cache := t.TempDir()
	t.Setenv("TMPDIR", cache)
	t.Setenv("TMP", cache)
	t.Setenv("TEMP", cache)
	cmd := exec.Command(os.Getenv("PCB_CLI"), "shot", board)
	raw, err := cmd.CombinedOutput()
	var shot obj
	if err != nil || json.Unmarshal(raw, &shot) != nil || shot["ok"] != true || strings.Count(strings.TrimSpace(string(raw)), "\n") != 0 {
		t.Fatalf("one-command shot: %v %s", err, raw)
	}
	data := shot["data"].(obj)
	if len(data) != 3 || data["view"] != "pcb" || shot["revision"] != float64(0) {
		t.Fatal(shot)
	}
	path := data["path"].(string)
	if !filepath.IsAbs(path) || filepath.Dir(filepath.Dir(path)) != cache {
		t.Fatal("unexpected temporary output", path)
	}
	readRenderPNG(t, path)
	other := runFixtureCLI(t, "", 0, nil, "shot", "--board", board, "--view", "schematic", "--focus", "U1")["data"].(obj)
	if other["view"] != "schematic" || other["path"] == path {
		t.Fatal(other)
	}
	readRenderPNG(t, other["path"].(string))
	fullPath := filepath.Join(cache, "full.png")
	full := run(0, nil, "render", "--focus", "U1", "--width", "128", "--height", "128", "--output", fullPath)["data"].(obj)
	brief := run(0, nil, "shot", "--focus", "U1", "--width", "128", "--height", "128", "--output", filepath.Join(cache, "brief.png"))["data"].(obj)
	a, _ := json.Marshal(full["warnings"])
	b, _ := json.Marshal(brief["warnings"])
	if len(full["warnings"].([]any)) == 0 || !bytes.Equal(a, b) {
		t.Fatal("shot lost warnings", full, brief)
	}
	if full["geometry"] == nil || full["targets"] == nil {
		t.Fatal("render lost detailed metadata", full)
	}
	entries, _ := os.ReadDir(cache)
	for _, args := range [][]string{
		{"shot", "--revision", "1"}, {"shot", "--focus", "missing"},
		{"shot", "--output", fullPath}, {"render"},
	} {
		code := 2
		if len(args) > 2 && (args[1] == "--revision" || args[1] == "--output") {
			code = 4
		}
		run(code, nil, args...)
	}
	runFixtureCLI(t, "", 2, nil, "shot", board, "--board", board)
	runFixtureCLI(t, "", 2, nil, "shot", board, board)
	remaining, _ := os.ReadDir(cache)
	if len(remaining) != len(entries) {
		t.Fatal("failed shot left temporary files", entries, remaining)
	}
	if after, _ := os.ReadFile(board); !bytes.Equal(before, after) {
		t.Fatal("shot changed source")
	}
}
