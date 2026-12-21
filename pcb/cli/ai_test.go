package main

import (
	"bytes"
	"os"
	"path/filepath"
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
