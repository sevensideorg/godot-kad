package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// Import independently usable KiCad symbol/footprint files with their model.
// The manifest records permission for each supplied file.
func importPart(ctx context.Context, input, output string) (obj, error) {
	if input == "-" {
		return failure(2, "part import needs a file path for relative assets"), nil
	}
	manifest, err := inputFile(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	raw, _ := json.Marshal(manifest)
	var job struct {
		Format, Prefix string
		ID, Version    string
		Rights         permission
		Source         string
		Files          map[string]string
		Archive        string
		Select         proSelection
	}
	if err = json.Unmarshal(raw, &job); err != nil {
		return failure(2, err.Error()), nil
	}
	if !assetKey.MatchString(job.ID) || !assetKey.MatchString(job.Version) || job.Rights.Cache != "allowed" || job.Rights.CommercialUse != "allowed" || job.Rights.Evidence == "" || job.Source == "" {
		return failure(2, "identity, source and commercial/cache rights required"), nil
	}
	if len(job.Files) == 0 && job.Archive == "" {
		return failure(2, "specify files to import"), nil
	}
	if job.Format != "" && job.Format != "kicad" && job.Format != "easyeda-std" && job.Format != "easyeda-pro" {
		return failure(2, "supported formats are kicad, easyeda-std and easyeda-pro"), nil
	}
	files := map[string][]byte{}
	for kind, source := range job.Files {
		if kind != "symbol" && kind != "footprint" && (kind != "device" || job.Format != "easyeda-pro") {
			return failure(2, "supported files are symbol, footprint and Pro device; import models with pcb asset"), nil
		}
		b, e := readCAD(absoluteInput(input, source))
		if e != nil {
			return failure(2, e.Error()), nil
		}
		files[kind] = b
	}
	var pro map[string][]byte
	var identities obj
	var archive []byte
	var archiveInfo obj
	if job.Archive != "" {
		if job.Format != "easyeda-pro" || len(files) != 0 {
			return failure(2, "archive requires easyeda-pro and cannot be combined with files"), nil
		}
		archive, err = readCAD(absoluteInput(input, job.Archive))
		if err != nil {
			return failure(2, err.Error()), nil
		}
		var docs map[string]proDocument
		files, docs, archiveInfo, err = loadProArchive(archive, job.Select)
		if err != nil {
			r := failure(5, err.Error())
			r["data"] = archiveInfo
			return r, nil
		}
		pro, identities, err = convertProDocs(docs, job.ID, job.Prefix)
		job.Files = map[string]string{}
		for kind := range files {
			job.Files[kind] = kind
		}
	} else if job.Select != (proSelection{}) {
		return failure(2, "select requires archive"), nil
	}
	if job.Format == "easyeda-pro" {
		if job.Archive == "" {
			pro, identities, err = convertPro(files, job.ID, job.Prefix)
		}
		if err != nil {
			return failure(5, err.Error()), nil
		}
	}
	parent := filepath.Join(output, "assets", "cad", job.ID)
	if err = os.MkdirAll(parent, 0700); err != nil {
		return nil, err
	}
	dest := filepath.Join(parent, job.Version)
	if _, err = os.Lstat(dest); !os.IsNotExist(err) {
		return failure(4, "part version exists"), nil
	}
	stage, err := os.MkdirTemp(parent, ".import-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(stage)
	names := map[string]string{"symbol": "symbol.kicad_sym", "footprint": "footprint.kicad_mod", "device": "device.json"}
	hashes := obj{}
	if archive != nil {
		if err = os.WriteFile(filepath.Join(stage, "source-project.zip"), archive, 0600); err != nil {
			return nil, err
		}
		hashes["source-project.zip"] = fmt.Sprintf("%x", sha256.Sum256(archive))
	}
	readOnly := false
	for _, kind := range []string{"symbol", "footprint", "device"} {
		source, ok := job.Files[kind]
		if !ok {
			continue
		}
		name := names[kind]
		path := absoluteInput(input, source)
		b := files[kind]
		var e error
		converted := job.Format == "easyeda-std" || job.Format == "easyeda-pro"
		if converted {
			original := "source-" + kind + ".json"
			if job.Format == "easyeda-pro" {
				original = "source-" + kind + ".jsonl"
			}
			if e = os.WriteFile(filepath.Join(stage, original), b, 0600); e != nil {
				return nil, e
			}
			hashes[original] = fmt.Sprintf("%x", sha256.Sum256(b))
			if job.Format == "easyeda-pro" {
				b = pro[kind]
				if kind == "symbol" {
					name = "symbol.json"
				}
			} else {
				var doc obj
				if err := json.Unmarshal(b, &doc); err != nil {
					return failure(2, err.Error()), nil
				}
				if kind == "footprint" {
					b, e = stdFootprint(doc, job.ID)
				} else {
					b, e = stdSymbol(doc, job.Prefix)
					name = "symbol.json"
				}
				if e != nil {
					return failure(5, e.Error()), nil
				}
			}
		}
		var validation obj
		if kind == "device" {
			validation = success(obj{})
		} else if kind == "symbol" {
			if converted {
				validation = success(obj{})
			} else {
				validation, e = symbolLibrary(ctx, obj{"input": path})
			}
		} else {
			stem := strings.TrimSuffix(filepath.Base(path), filepath.Ext(path))
			if converted {
				stem = job.ID
			}
			name = filepath.Join(job.ID+".pretty", stem+".kicad_mod")
			if e = os.MkdirAll(filepath.Dir(filepath.Join(stage, name)), 0700); e != nil {
				return nil, e
			}
			validation, e = call(ctx, "", obj{"command": "previewFootprint", "archive": true, "module": string(b), "package": job.ID + ":" + stem})
		}
		if e != nil {
			return nil, e
		}
		if kind == "footprint" && validation["ok"] == true {
			if fp, _ := validation["data"].(obj)["footprint"].(obj); fp != nil && fp["editable"] == false {
				readOnly = true
			}
		}
		if validation["ok"] != true {
			return validation, nil
		}
		if e = os.WriteFile(filepath.Join(stage, name), b, 0600); e != nil {
			return nil, e
		}
		hashes[name] = fmt.Sprintf("%x", sha256.Sum256(b))
	}
	if err = writeJSON(filepath.Join(stage, "cad.json"), obj{"id": job.ID, "version": job.Version, "format": job.Format, "rights": job.Rights, "source": job.Source, "files": hashes, "documents": identities, "archive": archiveInfo, "readOnly": readOnly, "curveToleranceMm": stdTolerance}); err != nil {
		return nil, err
	}
	if err = ctx.Err(); err != nil {
		return nil, err
	}
	if err = publishDir(stage, dest); err != nil {
		return nil, err
	}
	return success(obj{"path": dest, "files": hashes, "documents": identities, "readOnly": readOnly, "curveToleranceMm": stdTolerance, "pinMapping": "requires schematic verification", "model": "not imported", "symbolGraphics": "EasyEDA symbols use generated graphics with imported pin names/types"}), nil
}
