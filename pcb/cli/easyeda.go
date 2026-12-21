package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"strconv"
	"strings"
)

func stdNumber(s string) (float64, error) {
	n, e := strconv.ParseFloat(s, 64)
	if e != nil || math.IsNaN(n) || math.IsInf(n, 0) || math.Abs(n) > 1e6 {
		return 0, errors.New("invalid EasyEDA coordinate")
	}
	return n, nil
}
func stdHead(doc obj) (float64, float64, string, error) {
	if text, ok := doc["head"].(string); ok {
		fields := strings.Split(text, "~")
		if len(fields) < 4 {
			return 0, 0, "", errors.New("short legacy Std header")
		}
		x, err := stdNumber(fields[2])
		if err != nil {
			return 0, 0, "", err
		}
		y, err := stdNumber(fields[3])
		return x, y, fields[0], err
	}
	head, ok := doc["head"].(obj)
	if !ok {
		return 0, 0, "", errors.New("expected EasyEDA Std head object")
	}
	x, err := stdNumber(fmt.Sprint(head["x"]))
	if err != nil {
		return 0, 0, "", err
	}
	y, err := stdNumber(fmt.Sprint(head["y"]))
	if err != nil {
		return 0, 0, "", err
	}
	return x, y, fmt.Sprint(head["docType"]), nil
}

// Standalone footprint conversion shares path/pad geometry with all graphic shapes.
func stdFootprint(doc obj, id string) ([]byte, error) {
	ox, oy, kind, err := stdHead(doc)
	if err != nil {
		return nil, err
	}
	if kind != "4" {
		return nil, errors.New("expected a standalone Std footprint, docType 4")
	}
	shapes, ok := doc["shape"].([]any)
	if !ok || len(shapes) > 16384 {
		return nil, errors.New("invalid shape array")
	}
	lines := []string{fmt.Sprintf("(footprint %q (version 20241229) (generator pcb_studio) (layer \"F.Cu\")", id),
		`(property "Reference" "REF**" (at 0 -2) (layer "F.SilkS") (hide yes) (effects (font (size 1 1) (thickness 0.15))))`,
		fmt.Sprintf("(property \"Value\" %q (at 0 2) (layer \"F.Fab\") (hide yes) (effects (font (size 1 1) (thickness 0.15))))", id)}
	pads := 0
	for _, raw := range shapes {
		row, ok := raw.(string)
		if !ok {
			return nil, errors.New("invalid Std shape")
		}
		f := strings.Split(row, "~")
		if f[0] == "PAD" {
			text, e := stdPad(f, ox, oy)
			if e != nil {
				return nil, e
			}
			lines = append(lines, text)
			pads++
			continue
		}
		graphics, e := stdShape(f, ox, oy)
		if e != nil {
			return nil, fmt.Errorf("%s: %w", f[0], e)
		}
		if f[0] == "TEXT" && (f[1] == "P" || f[1] == "N") {
			which := 1
			if f[1] == "N" {
				which = 2
			}
			lines[which] = graphics[0]
		} else {
			lines = append(lines, graphics...)
		}
	}
	if pads == 0 {
		return nil, errors.New("no pads")
	}
	return []byte(strings.Join(append(lines, ")"), "\n")), nil
}
func stdSymbol(doc obj, prefix string) ([]byte, error) {
	_, _, kind, err := stdHead(doc)
	if err != nil {
		return nil, err
	}
	if kind != "2" && kind != "7" {
		return nil, errors.New("expected standalone Std symbol")
	}
	if prefix == "" {
		return nil, errors.New("symbol prefix required")
	}
	shapes, ok := doc["shape"].([]any)
	if !ok {
		return nil, errors.New("expected symbol shapes")
	}
	pins := obj{}
	for _, raw := range shapes {
		s, ok := raw.(string)
		if !ok {
			return nil, errors.New("invalid symbol shape")
		}
		fields := strings.Split(s, "~")
		if fields[0] != "P" {
			if !strings.Contains("|R|E|L|PL|PG|PT|A|T|", "|"+fields[0]+"|") {
				return nil, errors.New("unsupported symbol shape " + fields[0])
			}
			continue
		}
		segments := strings.Split(s, "^^")
		if len(segments) < 5 || len(fields) < 4 {
			return nil, errors.New("short pin")
		}
		name, number := strings.Split(segments[3], "~"), strings.Split(segments[4], "~")
		if len(name) < 5 || len(number) < 5 || number[4] == "" || pins[number[4]] != nil {
			return nil, errors.New("invalid or duplicate pin number")
		}
		typ, ok := map[string]string{"0": "unspecified", "1": "input", "2": "output", "3": "bidirectional", "4": "power_in"}[fields[2]]
		if !ok {
			return nil, errors.New("unknown pin electrical type")
		}
		pins[number[4]] = obj{"label": name[4], "type": typ}
	}
	if len(pins) == 0 {
		return nil, errors.New("symbol has no pins")
	}
	return json.MarshalIndent(obj{"prefix": prefix, "pins": pins}, "", "  ")
}
