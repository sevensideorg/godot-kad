package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestPrivateProjectLibraries(t *testing.T) {
	project, copy := t.TempDir(), t.TempDir()
	lib := filepath.Join(t.TempDir(), "Local.pretty")
	os.Mkdir(lib, 0700)
	os.WriteFile(filepath.Join(lib, "R.kicad_mod"), []byte("fixture"), 0600)
	t.Setenv("PCB_FOOTPRINT_DIR", lib)
	original := `(fp_lib_table (version 7) (lib (name "Local")(type "KiCad")(uri "${KIPRJMOD}/Chosen.pretty")(options "")(descr "Keep my choice")))`
	os.WriteFile(filepath.Join(project, "fp-lib-table"), []byte(original), 0600)
	board := filepath.Join(project, "Board.kicad_pcb")
	if _, err := copyProject(copy, board, `(footprint "Starter:R_0805")`); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(filepath.Join(copy, "fp-lib-table"))
	if err != nil {
		t.Fatal(err)
	}
	table := string(b)
	if !strings.Contains(table, `(name "Starter")`) || strings.Count(table, `(name "Local")`) != 1 || !strings.Contains(table, filepath.ToSlash(project)+"/Chosen.pretty") || !strings.Contains(table, "Keep my choice") {
		t.Fatal(table)
	}
	after, _ := os.ReadFile(filepath.Join(project, "fp-lib-table"))
	if string(after) != original {
		t.Fatal("modified source library table")
	}
	other := t.TempDir()
	if _, err := copyProject(other, filepath.Join(t.TempDir(), "Board.kicad_pcb"), `(footprint "Starter:R_0805")`); err != nil {
		t.Fatal(err)
	}
	b, _ = os.ReadFile(filepath.Join(other, "fp-lib-table"))
	if !strings.Contains(string(b), filepath.ToSlash(lib)) || !strings.Contains(string(b), `(name "Starter")`) {
		t.Fatal("installed/embedded library missing")
	}
}
