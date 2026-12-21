package main

import (
	"bufio"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
)

// Pro 3.x/4.x snapshots contain JSON envelopes and payloads separated by ||.
// Parse JSON before the separator: attribute values may themselves contain ||.
type proRecord struct {
	Type, ID string
	Data     obj
}
type proDocument struct {
	Kind, UUID string
	Records    []proRecord
}

func readPro(b []byte, kind string) (proDocument, error) {
	b = bytes.TrimPrefix(b, []byte{0xef, 0xbb, 0xbf})
	if bytes.HasPrefix(bytes.TrimSpace(b), []byte("[")) {
		return readLegacyPro(b, kind)
	}
	doc := proDocument{}
	scan := bufio.NewScanner(bytes.NewReader(b))
	scan.Buffer(make([]byte, 4096), 16<<20)
	seen := map[string]bool{}
	line := 0
	for scan.Scan() {
		line++
		s := strings.TrimSpace(scan.Text())
		if s == "" {
			continue
		}
		fail := func(err error) (proDocument, error) {
			return doc, fmt.Errorf("Pro line %d: %w", line, err)
		}
		dec := json.NewDecoder(strings.NewReader(s))
		var head struct{ Type, ID string }
		if err := dec.Decode(&head); err != nil {
			return fail(errors.New("expected Pro snapshot record; use archive in the manifest for ZIP containers"))
		}
		rest := strings.TrimSpace(s[dec.InputOffset():])
		if !strings.HasPrefix(rest, "||") {
			return fail(errors.New("missing || separator"))
		}
		dec = json.NewDecoder(strings.NewReader(rest[2:]))
		var data obj
		if err := dec.Decode(&data); err != nil {
			return fail(err)
		}
		tail := strings.TrimSpace(rest[2:][dec.InputOffset():])
		if tail != "" && tail != "|" {
			return fail(errors.New("unexpected text after record"))
		}
		if data == nil || head.Type == "" {
			return fail(errors.New("deletion/change logs are not document snapshots"))
		}
		if head.Type == "DOCHEAD" {
			if doc.Kind != "" || len(doc.Records) != 0 {
				return fail(errors.New("provide one standalone document per file"))
			}
			doc.Kind, doc.UUID = proText(data, "docType"), proText(data, "uuid")
			if doc.Kind != kind || doc.UUID == "" {
				return fail(fmt.Errorf("expected %s DOCHEAD with uuid", kind))
			}
			continue
		}
		if doc.Kind == "" || head.ID == "" || seen[head.ID] {
			return fail(errors.New("missing DOCHEAD/id or duplicate id; export a current snapshot"))
		}
		seen[head.ID] = true
		doc.Records = append(doc.Records, proRecord{head.Type, head.ID, data})
		if len(doc.Records) > 16384 {
			return fail(errors.New("too many Pro records"))
		}
	}
	if err := scan.Err(); err != nil {
		return doc, err
	}
	if doc.Kind == "" || len(doc.Records) == 0 {
		return doc, io.ErrUnexpectedEOF
	}
	return doc, nil
}

func proText(m obj, key string) string { s, _ := m[key].(string); return s }
func proNumber(m obj, key string) (float64, error) {
	n, ok := m[key].(float64)
	if !ok {
		return 0, fmt.Errorf("Pro %s must be a number", key)
	}
	return stdNumber(fmt.Sprint(n))
}

// Pin properties are ATTR records whose parentId points to a PIN, not a PART.
// PCB Studio's symbol contract uses generated graphics; retain the source file.
func proSymbol(doc proDocument, prefix string) ([]byte, error) {
	valid := func(s string) bool {
		return s != "" && len(s) <= 128 && strings.IndexFunc(s, func(c rune) bool { return c < 32 }) < 0
	}
	if !valid(prefix) {
		return nil, errors.New("valid symbol prefix required (1..128 bytes, no controls)")
	}
	attrs := map[string]map[string]string{}
	for _, r := range doc.Records {
		if r.Type == "META" && r.Data["docType"] != nil && r.Data["docType"] != float64(2) {
			return nil, errors.New("Pro symbol must be a component (META docType 2)")
		}
		if r.Type == "ATTR" {
			parent, key := proText(r.Data, "parentId"), proText(r.Data, "key")
			if attrs[parent] == nil {
				attrs[parent] = map[string]string{}
			}
			if _, exists := attrs[parent][key]; exists || key == "" {
				return nil, fmt.Errorf("Pro ATTR %s: duplicate or empty attribute key", r.ID)
			}
			attrs[parent][key] = proText(r.Data, "value")
		}
	}
	pins := obj{}
	for _, r := range doc.Records {
		if r.Type != "PIN" {
			// Symbol graphics are regenerated, never treated as footprint shapes.
			if !strings.Contains("|META|PART|ATTR|CANVAS|GROUP|LINE|ARC|RECT|CIRCLE|ELLIPSE|POLY|BEZIER|TEXT|", "|"+r.Type+"|") {
				return nil, fmt.Errorf("unsupported Pro symbol record %s (%s)", r.Type, r.ID)
			}
			continue
		}
		a := attrs[r.ID]
		number := a["Pin Number"]
		if !valid(number) || pins[number] != nil || len(pins) >= 1024 || (a["Pin Name"] != "" && !valid(a["Pin Name"])) {
			return nil, fmt.Errorf("Pro PIN %s: missing/duplicate pin number; multipart units must have unique physical pins", r.ID)
		}
		typ, ok := map[string]string{"IN": "input", "OUT": "output", "BI": "bidirectional", "Power": "power_in", "Ground": "power_in", "Passive": "passive", "Undefined": "unspecified", "HIZ": "tri_state", "Open Collector": "open_collector", "Open Emitter": "open_emitter", "Terminator": "passive"}[a["Pin Type"]]
		if !ok {
			return nil, fmt.Errorf("Pro PIN %s: unsupported Pin Type %q", r.ID, a["Pin Type"])
		}
		if a["NO_CONNECT"] == "yes" {
			typ = "no_connect"
		} else if a["NO_CONNECT"] != "" && a["NO_CONNECT"] != "no" {
			return nil, fmt.Errorf("Pro PIN %s: invalid NO_CONNECT", r.ID)
		}
		pins[number] = obj{"label": a["Pin Name"], "type": typ}
	}
	if len(pins) == 0 {
		return nil, errors.New("Pro symbol has no pins")
	}
	return json.MarshalIndent(obj{"prefix": prefix, "pins": pins}, "", "  ")
}

func proDevice(doc proDocument, docs map[string]proDocument) ([]byte, error) {
	attributes := obj(nil)
	for _, r := range doc.Records {
		if r.Type != "META" || attributes != nil {
			return nil, fmt.Errorf("unsupported Pro device record %s (%s)", r.Type, r.ID)
		}
		attributes, _ = r.Data["attributes"].(obj)
	}
	if attributes == nil {
		return nil, errors.New("Pro device META attributes required")
	}
	for kind, key := range map[string]string{"symbol": "Symbol", "footprint": "Footprint"} {
		if docs[kind].UUID == "" || proText(attributes, key) != docs[kind].UUID {
			return nil, fmt.Errorf("Pro device %s uuid does not match supplied %s document", key, kind)
		}
	}
	return json.MarshalIndent(obj{"uuid": doc.UUID, "attributes": attributes, "symbol": docs["symbol"].UUID, "footprint": docs["footprint"].UUID}, "", "  ")
}

func readCAD(path string) ([]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, (64<<20)+1))
	if len(b) > 64<<20 {
		return nil, errors.New("CAD file exceeds 64 MiB")
	}
	return b, err
}

func convertPro(files map[string][]byte, id, prefix string) (map[string][]byte, obj, error) {
	docs := map[string]proDocument{}
	for _, kind := range []string{"symbol", "footprint", "device"} {
		if files[kind] == nil {
			continue
		}
		doc, err := readPro(files[kind], strings.ToUpper(kind))
		if err != nil {
			return nil, nil, fmt.Errorf("%s: %w", kind, err)
		}
		docs[kind] = doc
	}
	return convertProDocs(docs, id, prefix)
}

func convertProDocs(docs map[string]proDocument, id, prefix string) (map[string][]byte, obj, error) {
	converted, identities := map[string][]byte{}, obj{}
	for _, kind := range []string{"symbol", "footprint", "device"} {
		doc, ok := docs[kind]
		if !ok {
			continue
		}
		identities[kind] = doc.UUID
		var b []byte
		var err error
		switch kind {
		case "symbol":
			b, err = proSymbol(doc, prefix)
		case "footprint":
			b, err = proFootprint(doc, id)
		case "device":
			b, err = proDevice(doc, docs)
		}
		if err != nil {
			return nil, nil, err
		}
		converted[kind] = b
	}
	if converted["symbol"] != nil && converted["footprint"] != nil {
		var symbol struct{ Pins map[string]obj }
		if err := json.Unmarshal(converted["symbol"], &symbol); err != nil {
			return nil, nil, err
		}
		pads := map[string]bool{}
		for _, r := range docs["footprint"].Records {
			if r.Type == "PAD" && proText(r.Data, "num") != "" && r.Data["plated"] != false && r.Data["layerId"] != float64(47) {
				pads[proText(r.Data, "num")] = true
			}
		}
		for pin := range symbol.Pins {
			if !pads[pin] {
				return nil, nil, fmt.Errorf("Pro symbol pin %q has no matching electrical pad", pin)
			}
		}
		for pad := range pads {
			if symbol.Pins[pad] == nil {
				return nil, nil, fmt.Errorf("Pro electrical pad %q has no matching symbol pin", pad)
			}
		}
	}
	return converted, identities, nil
}
