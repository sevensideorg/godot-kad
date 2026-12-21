package main

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"testing"
)

func legacyProFixture(t *testing.T) map[string][]byte {
	t.Helper()
	files := map[string][]byte{}
	for kind, ext := range map[string]string{"symbol": "esym", "footprint": "efoo"} {
		b, e := os.ReadFile("../tests/fixtures/easyeda-pro/legacy." + ext)
		if e != nil {
			t.Fatal(e)
		}
		files[kind] = b
	}
	return files
}

func proTestZIP(t *testing.T, entries map[string][]byte) []byte {
	t.Helper()
	var out bytes.Buffer
	w := zip.NewWriter(&out)
	keys := make([]string, 0, len(entries))
	for k := range entries {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		h := &zip.FileHeader{Name: k, Method: zip.Store}
		if k == "symlink" {
			h.SetMode(os.ModeSymlink | 0777)
		}
		f, e := w.CreateHeader(h)
		if e != nil {
			t.Fatal(e)
		}
		if _, e = f.Write(entries[k]); e != nil {
			t.Fatal(e)
		}
	}
	if e := w.Close(); e != nil {
		t.Fatal(e)
	}
	return out.Bytes()
}

func proProjectEntries(t *testing.T, legacy bool) map[string][]byte {
	t.Helper()
	files := proFixture(t)
	sym, fp := "pro-symbol", "pro-footprint"
	if legacy {
		files = legacyProFixture(t)
		sym, fp = "legacy-symbol", "legacy-footprint"
	}
	metadata := obj{"devices": obj{"device-A": obj{"title": "Same title", "attributes": obj{"Symbol": sym, "Footprint": fp}}}, "symbols": obj{sym: obj{"title": "Same title"}}, "footprints": obj{fp: obj{"title": "Same title"}}}
	b, e := json.Marshal(metadata)
	if e != nil {
		t.Fatal(e)
	}
	return map[string][]byte{"project.json": b, "SYMBOL/" + sym + ".esym": files["symbol"], "FOOTPRINT/" + fp + ".efoo": files["footprint"], "PCB/ignored.epcb": []byte("board routes are not part of a part import")}
}

func TestLegacyPro(t *testing.T) {
	files := legacyProFixture(t)
	converted, _, err := convertPro(files, "Legacy", "U")
	if err != nil {
		t.Fatal(err)
	}
	for kind, b := range files {
		doc, e := readPro(b, strings.ToUpper(kind))
		if e != nil {
			t.Fatal(e)
		}
		doc.UUID = kind + "-uuid"
		snapshot, e := proSnapshot(doc)
		if e != nil {
			t.Fatal(e)
		}
		files[kind] = snapshot
	}
	modern, _, err := convertPro(files, "Legacy", "U")
	if err != nil {
		t.Fatal(err)
	}
	for kind := range converted {
		if !bytes.Equal(modern[kind], converted[kind]) {
			t.Fatal("geometry depends on wire format", kind)
		}
	}
	for _, edit := range []struct{ old, new string }{
		{`"FOOTPRINT","1.8"`, `"FOOTPRINT","2.0"`}, {`"CANVAS",100,200`, `"CANVAS",100`},
		{`"PAD","e1"`, `"UNKNOWN","e1"`},
		{`"SLOT",80,30`, `"RECT",80,30`}, {`"RECT",80,40,25`, `"RECT",80,40,80`},
	} {
		copy := legacyProFixture(t)
		if !bytes.Contains(copy["footprint"], []byte(edit.old)) {
			t.Fatal("missing test input", edit.old)
		}
		copy["footprint"] = bytes.Replace(copy["footprint"], []byte(edit.old), []byte(edit.new), 1)
		if _, _, e := convertPro(copy, "Legacy", "U"); e == nil {
			t.Fatal("bad legacy document accepted", edit)
		}
	}
	aliases := legacyProFixture(t)
	aliases["symbol"] = bytes.ReplaceAll(bytes.ReplaceAll(aliases["symbol"], []byte("Pin Name"), []byte("NAME")), []byte("Pin Number"), []byte("NUMBER"))
	if _, _, e := convertPro(aliases, "Aliases", "U"); e != nil {
		t.Fatal(e)
	}
}

func TestProZIP(t *testing.T) {
	for _, legacy := range []bool{false, true} {
		entries := proProjectEntries(t, legacy)
		wrapped := map[string][]byte{}
		for name, b := range entries {
			wrapped["wrapped/"+name] = b
		}
		files, docs, info, err := loadProArchive(proTestZIP(t, wrapped), proSelection{})
		if err != nil || info["metadata"] != "wrapped/project.json" || len(files) != 3 {
			t.Fatal(info, err)
		}
		if _, _, err = convertProDocs(docs, "FromZip", "U"); err != nil {
			t.Fatal(err)
		}
	}
	base := proProjectEntries(t, false)
	var index obj
	json.Unmarshal(base["project.json"], &index)
	index["devices"].(obj)["device-B"] = index["devices"].(obj)["device-A"]
	base["project.json"], _ = json.Marshal(index)
	_, _, info, err := loadProArchive(proTestZIP(t, base), proSelection{})
	if err == nil || len(info["devices"].([]obj)) != 2 {
		t.Fatal("ambiguous selection accepted", info, err)
	}
	if _, _, _, e := loadProArchive(proTestZIP(t, base), proSelection{Device: "device-B"}); e != nil {
		t.Fatal(e)
	}
	for _, selection := range []proSelection{{Device: "missing"}, {Device: "device-A", Symbol: "different"}, {Footprint: "missing"}} {
		if _, _, _, e := loadProArchive(proTestZIP(t, base), selection); e == nil {
			t.Fatal("bad selection accepted", selection)
		}
	}
	for _, name := range []string{"../escape", "/absolute", "C:/escape", "dir\\file", "a/../b", "PROJECT.JSON", "symlink", "second/project.json", "second/pro-footprint.efoo"} {
		entries := proProjectEntries(t, false)
		entries[name] = []byte("bad")
		if _, _, _, e := loadProArchive(proTestZIP(t, entries), proSelection{}); e == nil {
			t.Fatal("unsafe or ambiguous ZIP accepted", name)
		}
	}
	for _, bad := range []string{"missing", "uuid", "pins", "crc"} {
		entries := proProjectEntries(t, false)
		switch bad {
		case "missing":
			delete(entries, "FOOTPRINT/pro-footprint.efoo")
		case "uuid":
			entries["FOOTPRINT/pro-footprint.efoo"] = bytes.Replace(entries["FOOTPRINT/pro-footprint.efoo"], []byte(`"uuid":"pro-footprint"`), []byte(`"uuid":"wrong"`), 1)
		case "pins":
			entries["SYMBOL/pro-symbol.esym"] = bytes.Replace(entries["SYMBOL/pro-symbol.esym"], []byte(`"value":"3"`), []byte(`"value":"99"`), 1)
		}
		data := proTestZIP(t, entries)
		if bad == "crc" {
			i := bytes.Index(data, []byte("Synthetic Pro geometry"))
			data[i] = 'X'
		}
		_, docs, _, e := loadProArchive(data, proSelection{})
		if e == nil {
			_, _, e = convertProDocs(docs, "Bad", "U")
		}
		if e == nil {
			t.Fatal("invalid ZIP accepted", bad)
		}
	}
	for _, bad := range []string{"entry-size", "total-size", "encrypted", "entry-count"} {
		var out bytes.Buffer
		w := zip.NewWriter(&out)
		count, size, flags := 1, uint64(0), uint16(0)
		switch bad {
		case "entry-size":
			size = 65 << 20
		case "total-size":
			count, size = 5, 60<<20
		case "encrypted":
			flags = 1
		case "entry-count":
			count = 8193
		}
		for i := 0; i < count; i++ {
			h := &zip.FileHeader{Name: fmt.Sprintf("file-%d", i), Method: zip.Store, Flags: flags, UncompressedSize64: size}
			if _, e := w.CreateRaw(h); e != nil {
				t.Fatal(e)
			}
		}
		if e := w.Close(); e != nil {
			t.Fatal(e)
		}
		_, _, _, e := loadProArchive(out.Bytes(), proSelection{})
		if e == nil || strings.Contains(e.Error(), "metadata index") {
			t.Fatal("ZIP resource/flag check not enforced", bad, e)
		}
	}
}

func TestProZIPWorkflow(t *testing.T) {
	_, _, run := boardFixture(t)
	dir := t.TempDir()
	archive := proTestZIP(t, proProjectEntries(t, true))
	source, input := filepath.Join(dir, "project.zip"), filepath.Join(dir, "manifest.json")
	if e := os.WriteFile(source, archive, 0600); e != nil {
		t.Fatal(e)
	}
	job := obj{"id": "LegacyZip", "version": "1", "format": "easyeda-pro", "prefix": "U", "source": "repository synthetic project", "rights": permission{"allowed", "allowed", "allowed", "allowed", "MIT fixture"}, "archive": "project.zip"}
	if e := writeJSON(input, job); e != nil {
		t.Fatal(e)
	}
	result := run(0, nil, "part", "import", "--input", input, "--output", dir)["data"].(obj)
	dest := result["path"].(string)
	original, e := os.ReadFile(filepath.Join(dest, "source-project.zip"))
	if e != nil || !bytes.Equal(original, archive) {
		t.Fatal("source ZIP not retained", e)
	}
	if result["documents"].(obj)["symbol"] != "legacy-symbol" {
		t.Fatal(result)
	}
	run(4, nil, "part", "import", "--input", input, "--output", dir)
	library := filepath.Join(dest, "LegacyZip.pretty")
	if python := zonePython(); python != "" {
		code := `import pcbnew,sys
fp=pcbnew.FootprintLoad(sys.argv[1],"LegacyZip")
p={p.GetNumber():p for p in fp.Pads()}
assert len(p)==2
assert abs(pcbnew.ToMM(p["1"].GetPosition().x)+.508)<1e-6
assert abs(pcbnew.ToMM(p["1"].GetPosition().y)+.762)<1e-6
assert abs(p["1"].GetRoundRectRadiusRatio()-.25)<1e-9
assert abs(pcbnew.ToMM(p["1"].GetLocalSolderMaskMargin())-.0508)<1e-6
assert abs(pcbnew.ToMM(p["2"].GetPosition().x)-1.524)<1e-6
assert abs(pcbnew.ToMM(p["2"].GetPosition().y)-1.016)<1e-6
assert abs(pcbnew.ToMM(p["2"].GetDrillSize().x)-.762)<1e-6
assert abs(pcbnew.ToMM(p["2"].GetDrillSize().y)-2.032)<1e-6
`
		if out, e := exec.Command(python, "-I", "-c", code, library).CombinedOutput(); e != nil {
			t.Fatalf("legacy KiCad oracle: %v %s", e, out)
		}
	}
	bad := proProjectEntries(t, true)
	delete(bad, "FOOTPRINT/legacy-footprint.efoo")
	os.WriteFile(source, proTestZIP(t, bad), 0600)
	job["id"] = "FailedZip"
	writeJSON(input, job)
	run(5, nil, "part", "import", "--input", input, "--output", dir)
	if _, e := os.Stat(filepath.Join(dir, "assets", "cad", "FailedZip", "1")); !os.IsNotExist(e) {
		t.Fatal("partial ZIP import published")
	}
}
