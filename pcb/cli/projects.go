package main

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"unicode/utf8"
)

// Use canonical KiCad 9 layer numbers, including the mask, paste, fabrication
// and courtyard layers used by the footprint library and manufacturing tools.
const emptyBoard = `(kicad_pcb (version 20241229) (generator "pcb_studio")
  (general (thickness %s))
  (paper "A4")
  (layers
    (0 "F.Cu" signal) (2 "B.Cu" signal)
    (9 "F.Adhes" user "F.Adhesive") (11 "B.Adhes" user "B.Adhesive")
    (13 "F.Paste" user) (15 "B.Paste" user)
    (5 "F.SilkS" user "F.Silkscreen") (7 "B.SilkS" user "B.Silkscreen")
    (1 "F.Mask" user) (3 "B.Mask" user)
    (17 "Dwgs.User" user "User.Drawings") (19 "Cmts.User" user "User.Comments")
    (21 "Eco1.User" user "User.Eco1") (23 "Eco2.User" user "User.Eco2")
    (25 "Edge.Cuts" user) (27 "Margin" user)
    (31 "F.CrtYd" user "F.Courtyard") (29 "B.CrtYd" user "B.Courtyard")
    (35 "F.Fab" user) (33 "B.Fab" user))
  (setup (pad_to_mask_clearance 0))
  (net 0 "")
  (gr_rect (start 0 0) (end %s %s)
    (stroke (width 0.05) (type default)) (fill no)
    (layer "Edge.Cuts") (uuid "%s"))
)
`

var reservedProject = regexp.MustCompile(`(?i)^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])$`)
var projectLength = regexp.MustCompile(`^([0-9]{1,4})(?:\.([0-9]{1,6}))?mm$`)

func validProjectName(s string) bool {
	stem, _, _ := strings.Cut(s, ".")
	return s != "" && utf8.ValidString(s) && len(s) <= 200 && strings.TrimSpace(s) == s &&
		!strings.HasSuffix(s, ".") && !strings.ContainsAny(s, `<>:"/\|?*`) &&
		strings.IndexFunc(s, func(r rune) bool { return r < 32 }) < 0 && !reservedProject.MatchString(strings.TrimSpace(stem))
}

// Recovery always publishes a separate board, even on a disk/session conflict.
func recoverBoard(ctx context.Context, board string, req obj) (obj, error) {
	out, _ := req["output"].(string)
	previous, _ := req["previous"].(bool)
	if board == "" || !strings.EqualFold(filepath.Ext(out), ".kicad_pcb") {
		return failure(2, "Choose a board and a new .kicad_pcb output"), nil
	}
	dest, err := filepath.Abs(out)
	if err != nil {
		return nil, err
	}
	if _, err = os.Lstat(dest); err == nil {
		return failure(4, "Recovery destination already exists"), nil
	} else if !os.IsNotExist(err) {
		return nil, err
	}
	query := obj{"command": "recover", "previous": previous}
	result, err := call(ctx, board, query)
	if err != nil || result["ok"] != true {
		return result, err
	}
	if strings.EqualFold(query["board"].(string), dest) {
		return failure(4, "Choose a path different from the original"), nil
	}
	data := result["data"].(obj)
	source, ok := data["source"].(string)
	if !ok || source == "" {
		return nil, errors.New("empty recovery snapshot")
	}
	f, err := os.CreateTemp(filepath.Dir(dest), ".pcb-recover-*")
	if err != nil {
		return nil, err
	}
	defer os.Remove(f.Name())
	_, err = f.WriteString(source)
	if err == nil {
		err = f.Sync()
	}
	closeErr := f.Close()
	if err != nil {
		return nil, err
	}
	if closeErr != nil {
		return nil, closeErr
	}
	if err = publishDir(f.Name(), dest); err != nil {
		return nil, err
	}
	delete(data, "source")
	data["board"], data["previous"] = dest, previous
	return result, nil
}

func boardForProject(path string) (string, error) {
	ext := filepath.Ext(path)
	if !strings.EqualFold(ext, ".kicad_pro") {
		return path, nil
	}
	info, err := os.Stat(path)
	if err != nil {
		return "", err
	}
	if !info.Mode().IsRegular() || info.Size() > maxFrame {
		return "", errors.New("expected a KiCad project file up to 64 MiB")
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return "", err
	}
	var project obj
	if json.Unmarshal(raw, &project) != nil || project == nil {
		return "", errors.New("invalid .kicad_pro JSON")
	}
	board := strings.TrimSuffix(path, ext) + ".kicad_pcb"
	if info, err = os.Stat(board); err != nil || !info.Mode().IsRegular() {
		return "", fmt.Errorf("no matching board for this project: %s", board)
	}
	return board, nil
}

func newProject(ctx context.Context, req obj) obj {
	name, _ := req["name"].(string)
	parent, _ := req["directory"].(string)
	if !validProjectName(name) {
		return failure(2, "Choose a valid Windows folder name, up to 200 UTF-8 bytes.")
	}
	if parent == "" {
		return failure(2, "Choose a parent folder.")
	}
	var dims []string
	for _, key := range []string{"width", "height", "thickness"} {
		raw, _ := req[key].(string)
		m := projectLength.FindStringSubmatch(raw)
		if m == nil {
			return failure(2, "Provide "+key+" in mm with up to six decimal places.")
		}
		nm, _ := strconv.ParseInt(m[1]+m[2]+strings.Repeat("0", 6-len(m[2])), 10, 64)
		if nm < 1 || nm > 2147483647 {
			return failure(2, "Choose a positive "+key+" within the KiCad coordinate range.")
		}
		dims = append(dims, strings.TrimSuffix(raw, "mm"))
	}
	parent, err := filepath.Abs(parent)
	if err != nil {
		return failure(3, err.Error())
	}
	dir := filepath.Join(parent, name)
	board := filepath.Join(dir, name+".kicad_pcb")
	project := filepath.Join(dir, name+".kicad_pro")
	var id [16]byte
	if _, err = rand.Read(id[:]); err != nil {
		return failure(3, err.Error())
	}
	id[6] = id[6]&15 | 64
	id[8] = id[8]&63 | 128
	uuid := fmt.Sprintf("%x-%x-%x-%x-%x", id[:4], id[4:6], id[6:8], id[8:10], id[10:])
	pcb := fmt.Sprintf(emptyBoard, dims[2], dims[0], dims[1], uuid)
	layers := req["layers"]
	if layers == nil {
		layers = 2
	}
	stack, err := call(ctx, "", obj{"command": "createStack", "count": layers, "thickness": req["thickness"], "source": pcb})
	if err != nil {
		return failure(3, err.Error())
	}
	if stack["ok"] != true {
		return stack
	}
	pcb = stack["data"].(obj)["source"].(string)
	settings, err := json.MarshalIndent(obj{
		"meta":   obj{"filename": filepath.Base(project), "version": 1},
		"board":  obj{"design_settings": obj{"rules": obj{}}},
		"boards": []any{}, "sheets": []any{}, "text_variables": obj{},
		"net_settings": obj{"classes": []any{}, "meta": obj{"version": 0}},
	}, "", "  ")
	if err != nil {
		return failure(3, err.Error())
	}
	// Claim the directory before creating either file. On failure clean up
	// only files we exclusively created, never an existing project tree.
	if err = os.Mkdir(dir, 0700); err != nil {
		if os.IsExist(err) {
			return failure(4, "Project folder already exists. Choose another name or open the existing board.")
		}
		return failure(3, err.Error())
	}
	created := []string{}
	for _, entry := range []struct {
		path string
		data []byte
	}{{board, []byte(pcb)}, {project, append(settings, '\n')}} {
		var f *os.File
		f, err = os.OpenFile(entry.path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err == nil {
			created = append(created, entry.path)
			_, err = f.Write(entry.data)
			if closeErr := f.Close(); err == nil {
				err = closeErr
			}
		}
		if err != nil {
			for _, path := range created {
				_ = os.Remove(path)
			}
			_ = os.Remove(dir)
			return failure(3, err.Error())
		}
	}
	return obj{"apiVersion": "1", "ok": true, "revision": nil, "data": obj{"name": name, "directory": dir, "board": board, "project": project}, "errors": []obj{}}
}
