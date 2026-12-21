package main

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

var assetKey = regexp.MustCompile("^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$")

func newAsset(ctx context.Context, directory, input string) (obj, error) {
	spec, err := inputFile(input)
	if err != nil {
		return failure(2, err.Error()), nil
	}
	id, _ := spec["id"].(string)
	version, _ := spec["version"].(string)
	for _, key := range []string{id, version} {
		if !assetKey.MatchString(key) || !filepath.IsLocal(key) || strings.HasSuffix(key, ".") {
			return failure(2, "invalid asset id or version"), nil
		}
	}
	root, err := filepath.Abs(directory)
	if err != nil {
		return nil, err
	}
	parent := filepath.Join(root, "assets", "parts", id)
	dest := filepath.Join(parent, version)
	if _, err = os.Lstat(dest); !os.IsNotExist(err) {
		return failure(4, "asset version already exists"), nil
	}
	for _, name := range []string{"assets", "parts", id} {
		root = filepath.Join(root, name)
		if err = os.Mkdir(root, 0700); err != nil && !os.IsExist(err) {
			return nil, err
		}
		if info, issue := os.Lstat(root); issue != nil || !info.IsDir() {
			return failure(3, "expected project directories without links"), nil
		}
	}
	tmp, err := os.MkdirTemp(parent, ".build-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(tmp)
	data, err := geometryWorker(ctx, obj{"spec": spec, "base": filepath.Dir(input), "dest": tmp})
	if err != nil {
		return nil, err
	}
	if msg, ok := data["error"].(string); ok {
		return failure(5, msg), nil
	}
	a, err := loadPart(tmp)
	if err == nil {
		_, err = a.mesh()
	}
	if err != nil {
		return failure(5, err.Error()), nil
	}
	if err = publishDir(tmp, dest); err != nil {
		return nil, err
	}
	data["path"] = filepath.Join(dest, "part.json")
	return obj{"apiVersion": "1", "ok": true, "revision": nil, "data": data, "errors": []obj{}}, nil
}

type assetSpec struct {
	ID, Version, Manufacturer, MPN, Package, Opening string
	EdgeMm                                           *float64
	ToleranceMm                                      float64
	Pads                                             [][]any
}
type partAsset struct {
	Spec               assetSpec
	Solid              bool
	StepHash, MeshHash string
	dir                string
}

func loadPart(dir string) (*partAsset, error) {
	a := &partAsset{dir: dir}
	buf, err := partFile(dir, "part.json", "", 2<<20)
	if err != nil {
		return nil, err
	}
	if err = json.Unmarshal(buf, a); err != nil {
		return nil, err
	}
	s := a.Spec
	if !assetKey.MatchString(s.ID) || !assetKey.MatchString(s.Version) || s.ToleranceMm <= 0 || s.ToleranceMm > 0.25 || len(s.Pads) > 1024 || len(a.MeshHash) != 64 || a.Solid && len(a.StepHash) != 64 {
		return nil, errors.New("invalid asset manifest")
	}
	for _, pin := range s.Pads {
		if len(pin) != 3 {
			return nil, errors.New("expected [number,x,y] pads")
		}
		_, n := pin[0].(string)
		_, x := pin[1].(float64)
		_, y := pin[2].(float64)
		if !n || !x || !y {
			return nil, errors.New("invalid pad coordinates")
		}
	}
	return a, nil
}

func partFile(dir, name, hash string, limit int64) ([]byte, error) {
	f, err := os.OpenInRoot(dir, name)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() > limit {
		return nil, errors.New("invalid or oversized asset file")
	}
	b, err := io.ReadAll(io.LimitReader(f, limit+1))
	if err != nil {
		return nil, err
	}
	if hash != "" && fmt.Sprintf("%x", sha256.Sum256(b)) != hash {
		return nil, errors.New("asset checksum mismatch")
	}
	return b, nil
}

// Reject malformed indices before a mesh reaches Godot's batch builder.
func (a *partAsset) mesh() (json.RawMessage, error) {
	if a.Solid {
		if _, err := partFile(a.dir, "model.step", a.StepHash, 64<<20); err != nil {
			return nil, err
		}
	}
	b, err := partFile(a.dir, "mesh.json", a.MeshHash, 8<<20)
	if err != nil {
		return nil, err
	}
	var groups []struct {
		Vertices [][]float64
		Faces    [][]int
		Material string
	}
	if err = json.Unmarshal(b, &groups); err != nil {
		return nil, err
	}
	bad := errors.New("invalid asset mesh")
	count := 0
	for _, g := range groups {
		if g.Material == "" || len(g.Faces) == 0 {
			return nil, bad
		}
		for _, v := range g.Vertices {
			if len(v) != 3 || math.Max(math.Abs(v[0]), math.Max(math.Abs(v[1]), math.Abs(v[2]))) > 1001 {
				return nil, bad
			}
		}
		for _, f := range g.Faces {
			if len(f) != 3 {
				return nil, bad
			}
			for _, index := range f {
				if index < 0 || index >= len(g.Vertices) {
					return nil, bad
				}
			}
		}
		count += len(g.Faces)
	}
	if count == 0 || count > 80000 {
		return nil, bad
	}
	return b, nil
}
