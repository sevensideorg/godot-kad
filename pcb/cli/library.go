package main

import (
	"context"
	"embed"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"unicode/utf8"
)

//go:embed starter/*.kicad_mod
var starter embed.FS

type catalog map[string]string

func scanLibrary(dir string) (catalog, error) {
	c := catalog{}
	entries, err := starter.ReadDir("starter")
	if err != nil {
		return nil, err
	}
	for _, e := range entries {
		c["Starter:"+strings.TrimSuffix(e.Name(), ".kicad_mod")] = "starter/" + e.Name()
	}
	roots := []string{dir}
	if dir == "" {
		roots = filepath.SplitList(os.Getenv("PCB_FOOTPRINT_DIR"))
		roots = append(roots, os.Getenv("KICAD9_FOOTPRINT_DIR"))
		if runtime.GOOS == "windows" {
			if base := os.Getenv("ProgramFiles"); base != "" {
				roots = append(roots, filepath.Join(base, "KiCad", "9.0", "share", "kicad", "footprints"))
			}
		} else {
			roots = append(roots, "/usr/share/kicad/footprints", "/usr/local/share/kicad/footprints")
		}
	}
	add := func(path string) error {
		list, err := os.ReadDir(path)
		if err != nil {
			return err
		}
		lib := strings.TrimSuffix(filepath.Base(path), ".pretty")
		for _, entry := range list {
			name := entry.Name()
			if !strings.HasSuffix(name, ".kicad_mod") || !entry.Type().IsRegular() {
				continue
			}
			key := lib + ":" + strings.TrimSuffix(name, ".kicad_mod")
			if _, found := c[key]; !found {
				c[key] = filepath.Join(path, name)
			}
		}
		return nil
	}
	for _, root := range roots {
		if root == "" {
			continue
		}
		path, err := filepath.Abs(root)
		if err != nil {
			return nil, err
		}
		if strings.HasSuffix(path, ".pretty") {
			if err = add(path); err != nil && dir != "" {
				return nil, err
			}
			continue
		}
		groups, err := os.ReadDir(path)
		if err != nil && dir != "" {
			return nil, err
		}
		for _, group := range groups {
			if group.IsDir() && strings.HasSuffix(group.Name(), ".pretty") {
				if err = add(filepath.Join(path, group.Name())); err != nil && dir != "" {
					return nil, err
				}
			}
		}
	}
	return c, nil
}

// Only names from the directory listing can select a file. Applicable plans
// carry the exact module bytes, so apply never reopens a library file.
func (c catalog) module(name string) (string, error) {
	path, ok := c[name]
	if !ok {
		return "", errors.New("footprint not found in library: " + name)
	}
	var data []byte
	var err error
	if strings.HasPrefix(path, "starter/") {
		data, err = starter.ReadFile(path)
	} else {
		stat, statErr := os.Lstat(path)
		if statErr != nil {
			return "", statErr
		}
		if !stat.Mode().IsRegular() {
			return "", errors.New("expected regular footprint file")
		}
		file, e := os.Open(path)
		if e != nil {
			return "", e
		}
		defer file.Close()
		data, err = io.ReadAll(io.LimitReader(file, 2<<20+1))
	}
	if err != nil {
		return "", err
	}
	if len(data) > 2<<20 || !utf8.Valid(data) {
		return "", errors.New("expected UTF-8 footprint up to 2 MiB")
	}
	return string(data), nil
}

func readKiCadFile(path, ext string, limit int64) (string, error) {
	stat, err := os.Stat(path)
	if err != nil {
		return "", err
	}
	if !strings.EqualFold(filepath.Ext(path), ext) || !stat.Mode().IsRegular() || stat.Size() == 0 || stat.Size() > limit {
		return "", fmt.Errorf("expected a nonempty %s file up to %d MiB: %s", ext, limit>>20, path)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	if !utf8.Valid(raw) {
		return "", fmt.Errorf("expected UTF-8 in %s", path)
	}
	return string(raw), nil
}

func symbolLibrary(ctx context.Context, req obj) (obj, error) {
	path, _ := req["input"].(string)
	var source string
	if path != "" {
		var err error
		source, err = readKiCadFile(path, ".kicad_sym", 16<<20)
		if err != nil {
			return failure(2, err.Error()), nil
		}
	}
	query := obj{"command": "symbols", "source": source}
	for _, key := range []string{"brief", "filter", "limit", "offset"} {
		if value, ok := req[key]; ok {
			query[key] = value
		}
	}
	return call(ctx, "", query)
}

func library(ctx context.Context, req obj) (obj, error) {
	dir, _ := req["directory"].(string)
	c, err := scanLibrary(dir)
	if err != nil {
		return nil, err
	}
	if name, _ := req["package"].(string); name != "" {
		raw, err := c.module(name)
		if err != nil {
			return nil, err
		}
		result, err := call(ctx, "", obj{"command": "previewFootprint", "module": raw, "package": name, "archive": true})
		if err == nil && result["ok"] == true {
			result["data"].(obj)["module"] = raw
		}
		return result, err
	}
	filter, _ := req["filter"].(string)
	tokens := strings.Fields(strings.ToLower(filter))
	names := []string{}
outer:
	for key := range c {
		lower := strings.ToLower(key)
		for _, token := range tokens {
			if !strings.Contains(lower, token) {
				continue outer
			}
		}
		names = append(names, key)
	}
	sort.Strings(names)
	total := len(names)
	if limit, ok := req["limit"].(int); ok {
		offset := req["offset"].(int)
		if limit < 1 || limit > 1000 || offset < 0 {
			return failure(2, "invalid page"), nil
		}
		offset = min(offset, total)
		names = names[offset:min(offset+limit, total)]
	}
	return obj{"apiVersion": "1", "ok": true, "revision": nil, "data": obj{"items": names, "total": total}, "errors": []obj{}}, nil
}

// Use only embedded files in temporary jobs and published sheet bundles.
func writeStarter(dir string) error {
	lib, err := fs.Sub(starter, "starter")
	if err != nil {
		return err
	}
	if err = os.CopyFS(filepath.Join(dir, "Starter.pretty"), lib); err != nil {
		return err
	}
	const table = `(fp_lib_table (version 7) (lib (name "Starter")(type "KiCad")(uri "${KIPRJMOD}/Starter.pretty")(options "")(descr "PCB Studio starter library")))`
	return os.WriteFile(filepath.Join(dir, "fp-lib-table"), []byte(table), 0600)
}
