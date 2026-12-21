package main

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path"
	"sort"
	"strings"
)

type proSelection struct {
	Device    string `json:"device,omitempty"`
	Symbol    string `json:"symbol,omitempty"`
	Footprint string `json:"footprint,omitempty"`
}

// Read selected documents in memory. Never extract an archive's paths to disk.
func loadProArchive(b []byte, selectDoc proSelection) (map[string][]byte, map[string]proDocument, obj, error) {
	info := obj{}
	z, err := zip.NewReader(bytes.NewReader(b), int64(len(b)))
	if err != nil {
		return nil, nil, info, err
	}
	if len(z.File) > 8192 {
		return nil, nil, info, fmt.Errorf("Pro archive exceeds 8192 entries")
	}
	entries := map[string]*zip.File{}
	var metadata *zip.File
	var total uint64
	for _, f := range z.File {
		name := strings.TrimSuffix(f.Name, "/")
		if name == "" || path.IsAbs(name) || path.Clean(name) != name || name == ".." || strings.HasPrefix(name, "../") || strings.ContainsAny(name, "\\:\x00") {
			return nil, nil, info, fmt.Errorf("unsafe ZIP path %q", f.Name)
		}
		if f.Mode()&os.ModeType != 0 && !f.FileInfo().IsDir() {
			return nil, nil, info, fmt.Errorf("non-regular ZIP entry %q", f.Name)
		}
		if f.Flags&1 != 0 {
			return nil, nil, info, fmt.Errorf("encrypted ZIP entries are unsupported")
		}
		key := strings.ToLower(name)
		if entries[key] != nil {
			return nil, nil, info, fmt.Errorf("duplicate ZIP path %q", f.Name)
		}
		entries[key] = f
		if f.UncompressedSize64 > 64<<20 || total > (256<<20)-f.UncompressedSize64 {
			return nil, nil, info, fmt.Errorf("Pro archive exceeds expanded size limits")
		}
		total += f.UncompressedSize64
		if !f.FileInfo().IsDir() && (path.Base(name) == "project.json" || path.Base(name) == "device.json" || path.Base(name) == "symbol.json" || path.Base(name) == "footprint.json") {
			if metadata != nil {
				return nil, nil, info, fmt.Errorf("multiple Pro metadata indexes in ZIP")
			}
			metadata = f
		}
	}
	if metadata == nil {
		return nil, nil, info, fmt.Errorf("Pro ZIP needs project.json or library metadata index")
	}
	read := func(f *zip.File) ([]byte, error) {
		r, e := f.Open()
		if e != nil {
			return nil, e
		}
		defer r.Close()
		data, e := io.ReadAll(io.LimitReader(r, (64<<20)+1))
		if len(data) > 64<<20 {
			return nil, fmt.Errorf("ZIP entry exceeds 64 MiB")
		}
		return data, e // Read to EOF also validates the ZIP CRC.
	}
	raw, err := read(metadata)
	if err != nil {
		return nil, nil, info, err
	}
	var index struct{ Devices, Symbols, Footprints map[string]obj }
	if err = json.Unmarshal(raw, &index); err != nil {
		return nil, nil, info, err
	}
	choices := []obj{}
	ids := make([]string, 0, len(index.Devices))
	for id := range index.Devices {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	for _, id := range ids {
		item := index.Devices[id]
		attrs, _ := item["attributes"].(obj)
		choices = append(choices, obj{"uuid": id, "title": item["title"], "symbol": proText(attrs, "Symbol"), "footprint": proText(attrs, "Footprint")})
	}
	info["devices"], info["metadata"] = choices, metadata.Name
	for kind, catalog := range map[string]map[string]obj{"symbols": index.Symbols, "footprints": index.Footprints} {
		list := []obj{}
		keys := make([]string, 0, len(catalog))
		for id := range catalog {
			keys = append(keys, id)
		}
		sort.Strings(keys)
		for _, id := range keys {
			list = append(list, obj{"uuid": id, "title": catalog[id]["title"]})
		}
		info[kind] = list
	}
	if selectDoc.Device == "" && selectDoc.Symbol == "" && selectDoc.Footprint == "" {
		if len(ids) != 1 {
			return nil, nil, info, fmt.Errorf("select.device required for a project with %d devices; available UUIDs are in data.devices", len(ids))
		}
		selectDoc.Device = ids[0]
	}
	docs, files := map[string]proDocument{}, map[string][]byte{}
	if selectDoc.Device != "" {
		device, ok := index.Devices[selectDoc.Device]
		if !ok {
			return nil, nil, info, fmt.Errorf("unknown device UUID %q", selectDoc.Device)
		}
		attrs, _ := device["attributes"].(obj)
		for _, ref := range []struct {
			key    string
			target *string
		}{{"Symbol", &selectDoc.Symbol}, {"Footprint", &selectDoc.Footprint}} {
			id := proText(attrs, ref.key)
			if id == "" || (*ref.target != "" && *ref.target != id) {
				return nil, nil, info, fmt.Errorf("device %s reference is missing or conflicts with selection", ref.key)
			}
			*ref.target = id
		}
		docs["device"] = proDocument{"DEVICE", selectDoc.Device, []proRecord{{"META", "META", device}}}
		files["device"], err = proSnapshot(docs["device"])
		if err != nil {
			return nil, nil, info, err
		}
	}
	root := path.Dir(metadata.Name)
	if root == "." {
		root = ""
	} else {
		root += "/"
	}
	for _, spec := range []struct {
		kind, id, ext string
		catalog       map[string]obj
	}{{"symbol", selectDoc.Symbol, ".esym", index.Symbols}, {"footprint", selectDoc.Footprint, ".efoo", index.Footprints}} {
		if spec.id == "" {
			continue
		}
		if _, ok := spec.catalog[spec.id]; !ok {
			return nil, nil, info, fmt.Errorf("%s UUID %q absent from project metadata", spec.kind, spec.id)
		}
		var found *zip.File
		for _, f := range z.File {
			if !f.FileInfo().IsDir() && strings.HasPrefix(f.Name, root) && path.Base(f.Name) == spec.id+spec.ext {
				if found != nil {
					return nil, nil, info, fmt.Errorf("ambiguous %s document UUID %q", spec.kind, spec.id)
				}
				found = f
			}
		}
		if found == nil {
			return nil, nil, info, fmt.Errorf("missing %s document for UUID %q", spec.kind, spec.id)
		}
		data, e := read(found)
		if e != nil {
			return nil, nil, info, e
		}
		doc, e := readPro(data, strings.ToUpper(spec.kind))
		if e != nil {
			return nil, nil, info, fmt.Errorf("%s: %w", found.Name, e)
		}
		if doc.UUID != "" && doc.UUID != spec.id {
			return nil, nil, info, fmt.Errorf("DOCHEAD UUID conflicts with ZIP/project identity for %s", found.Name)
		}
		doc.UUID = spec.id
		docs[spec.kind], files[spec.kind], info[spec.kind] = doc, data, found.Name
	}
	info["selection"] = selectDoc
	info["deviceCount"] = len(ids)
	for _, key := range []string{"devices", "symbols", "footprints"} {
		delete(info, key)
	}
	return files, docs, info, nil
}

func proSnapshot(doc proDocument) ([]byte, error) {
	var out bytes.Buffer
	rows := append([]proRecord{{"DOCHEAD", "", obj{"docType": doc.Kind, "uuid": doc.UUID}}}, doc.Records...)
	for _, r := range rows {
		head, e := json.Marshal(obj{"type": r.Type, "id": r.ID})
		if e != nil {
			return nil, e
		}
		data, e := json.Marshal(r.Data)
		if e != nil {
			return nil, e
		}
		fmt.Fprintf(&out, "%s||%s|\n", head, data)
	}
	return out.Bytes(), nil
}
