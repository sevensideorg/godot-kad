package main

import (
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"unicode/utf8"
)

var tableNames = regexp.MustCompile(`\(name\s+("(?:\\.|[^"\\])*"|[^\s()]+)\s*\)`)

// Keep the project's library choices in private KiCad jobs. Detect the same
// installed libraries as the public browser; never fabricate one from the board.
func copyFootprintTable(dir, board string) error {
	absolute, err := filepath.Abs(board)
	if err != nil {
		return err
	}
	raw := `(fp_lib_table (version 7))`
	source := filepath.Join(filepath.Dir(absolute), "fp-lib-table")
	if stat, err := os.Stat(source); err == nil && (!stat.Mode().IsRegular() || stat.Size() > 1<<20) {
		return fmt.Errorf("invalid footprint library table")
	}
	b, err := os.ReadFile(source)
	if err == nil {
		raw = string(b)
		quoted := strconv.Quote(filepath.ToSlash(filepath.Dir(absolute)))
		original := quoted[1 : len(quoted)-1]
		raw = strings.ReplaceAll(raw, "${KIPRJMOD}", original)
	} else if !os.IsNotExist(err) {
		return err
	} else if b, err = os.ReadFile(filepath.Join(dir, "fp-lib-table")); err == nil {
		raw = string(b)
	}
	if len(raw) > 1<<20 || !utf8.ValidString(raw) || !strings.HasPrefix(strings.TrimSpace(raw), "(fp_lib_table") || !balancedRules([]byte(raw)) {
		return fmt.Errorf("invalid footprint library table")
	}
	names := map[string]bool{}
	for _, m := range tableNames.FindAllStringSubmatch(raw, -1) {
		name := m[1]
		if strings.HasPrefix(name, `"`) {
			name, err = strconv.Unquote(name)
			if err != nil {
				return err
			}
		}
		names[name] = true
	}
	catalog, err := scanLibrary("")
	if err != nil {
		return err
	}
	libraries := map[string]string{}
	if !names["Starter"] {
		if stat, err := os.Stat(filepath.Join(dir, "Starter.pretty")); err == nil && stat.IsDir() {
			libraries["Starter"] = "${KIPRJMOD}/Starter.pretty"
		}
	}
	for key, path := range catalog {
		name, _, _ := strings.Cut(key, ":")
		if filepath.IsAbs(path) && !names[name] {
			libraries[name] = filepath.Dir(path)
		}
	}
	keys := make([]string, 0, len(libraries))
	for name := range libraries {
		keys = append(keys, name)
	}
	sort.Strings(keys)
	close := strings.LastIndex(raw, ")")
	var table strings.Builder
	table.WriteString(raw[:close])
	for _, name := range keys {
		fmt.Fprintf(&table, "\n (lib (name %q)(type \"KiCad\")(uri %q)(options \"\")(descr \"Detected by PCB Studio\"))", name, filepath.ToSlash(libraries[name]))
	}
	table.WriteString(")\n")
	return os.WriteFile(filepath.Join(dir, "fp-lib-table"), []byte(table.String()), 0600)
}
