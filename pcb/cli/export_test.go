package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestExport(t *testing.T) {
	board, original, run := boardFixture(t)
	dir := filepath.Dir(board)
	target := filepath.Join(dir, "出力 files")
	run(2, nil, "export")
	run(2, nil, "export", "--output", target, "--format", "step,step")
	run(2, nil, "export", "--output", target, "--format", "unknown")
	run(4, nil, "export", "--output", dir)
	run(4, nil, "export", "--output", target, "--revision", "1")
	run(124, nil, "export", "--output", target, "--timeout", "1ns")
	doctor := run(0, nil, "doctor")["data"].(obj)
	caps := doctor["kicadCli"].(obj)["exports"].(obj)
	if caps["gerber"] != true || caps["step"] != true || caps["drill"] != true || doctor["fullDrc"] != true {
		run(3, nil, "export", "--output", target, "--drc")
		if _, err := os.Stat(target); !os.IsNotExist(err) {
			t.Fatal("published output without KiCad")
		}
		return
	}
	// A pending via must appear in drill hits and DRC, without an implicit save.
	via := obj{"op": "addVia", "net": "2", "position": []string{"12mm", "7mm"}, "size": "0.7mm", "drill": "0.3mm"}
	plan := run(0, obj{"baseRevision": 0, "operations": []obj{via}}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
	run(0, plan, "apply", "--input", "-")
	run(4, nil, "export", "--output", target, "--revision", "0")
	report := run(0, nil, "export", "--output", target, "--revision", "1", "--drc")
	data := report["data"].(obj)
	if data["stale"] != false || data["dirty"] != true || data["revision"] != 1.0 || data["stepBoardOnly"] != true || data["drc"].(obj)["unconnected"] != 148.0 {
		t.Fatal("wrong export revision or report")
	}
	read := func(file string) []byte {
		t.Helper()
		b, err := os.ReadFile(filepath.Join(target, file))
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	var manifest obj
	raw := read("manifest.json")
	if json.Unmarshal(raw, &manifest) != nil || manifest["boardId"] != data["boardId"] || len(manifest["files"].([]any)) != 9 {
		t.Fatal("manifest mismatch")
	}
	for _, value := range manifest["files"].([]any) {
		item := value.(obj)
		payload := read(item["name"].(string))
		if item["sha256"] != fmt.Sprintf("%x", sha256.Sum256(payload)) || item["bytes"] != float64(len(payload)) {
			t.Fatal("file hash or size mismatch")
		}
		if item["kind"] == "step" && !bytes.Contains(payload, []byte("ISO-10303-21;")) {
			t.Fatal("missing STEP header")
		}
	}
	base := strings.TrimSuffix(filepath.Base(board), ".kicad_pcb")
	if !regexp.MustCompile(`(?m)^X12([.]0+)?Y-7([.]0+)?\r?$`).Match(read(base + "-PTH.drl")) {
		t.Fatal("unsaved drill missing")
	}
	run(4, nil, "export", "--output", target)
	if !bytes.Equal(raw, read("manifest.json")) {
		t.Fatal("overwrote existing manifest")
	}
	if b, err := os.ReadFile(board); err != nil || !bytes.Equal(b, original) {
		t.Fatal("original was changed")
	}
	single := run(0, nil, "export", "--format", "drill", "--output", target+"-drill")["data"].(obj)
	if single["drc"] != nil || len(single["files"].([]any)) != 2 {
		t.Fatal("unexpected drill output")
	}
	if files, _ := filepath.Glob(filepath.Join(dir, ".pcb-export-*")); len(files) != 0 {
		t.Fatal("staging directory leaked")
	}
}

func TestExportValidation(t *testing.T) {
	temp := t.TempDir()
	if _, err := verifyFiles(temp, "a", []string{"step"}, nil, false, nil); err == nil {
		t.Fatal("accepted missing STEP")
	}
	if err := os.WriteFile(filepath.Join(temp, "a.step"), []byte("ISO-10303-21;"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := verifyFiles(temp, "a", []string{"step"}, nil, false, nil); err == nil {
		t.Fatal("accepted truncated STEP")
	}
	if checkJob([]byte(`{"FilesAttributes":[{"Path":"a-F_Cu.gbr","FileFunction":"Copper"}]}`), []string{"F.Cu", "B.Cu"}, "a", nil) != nil {
		t.Fatal("accepted missing layer")
	}
	stage, other := filepath.Join(temp, "stage"), filepath.Join(temp, "output")
	if err := os.Mkdir(stage, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(other, 0700); err != nil {
		t.Fatal(err)
	}
	if err := publishDir(stage, other); err == nil {
		t.Fatal("replaced existing directory")
	}
	if err := publishDir(stage, other+"-new"); err != nil {
		t.Fatal(err)
	}
}
