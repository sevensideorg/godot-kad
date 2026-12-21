package main

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
)

// Freeze IDs and library bytes once. All later reviews and retries reuse this plan.
func preparePlan(plan obj, revision any, directory string) error {
	if revision != nil {
		if base, exists := plan["baseRevision"]; exists && fmt.Sprint(base) != fmt.Sprint(revision) {
			return errors.New("--revision differs from baseRevision")
		}
		plan["baseRevision"] = revision
	}
	if plan["baseRevision"] == nil {
		return errors.New("plan needs --revision or baseRevision")
	}
	var id [16]byte
	if _, err := rand.Read(id[:]); err != nil {
		return err
	}
	plan["transaction"] = hex.EncodeToString(id[:])
	var index catalog
	ops, _ := plan["operations"].([]any)
	for _, raw := range ops {
		op, _ := raw.(obj)
		switch op["op"] {
		case "setSheet", "addTrack", "addVia", "addZone", "setOutline", "addHole", "addSilk", "addCutout", "addFootprint", "duplicateFootprint", "replaceFootprint":
		default:
			continue
		}
		if (op["op"] == "addFootprint" || op["op"] == "replaceFootprint") && op["module"] == nil {
			var err error
			if index == nil {
				index, err = scanLibrary(directory)
				if err != nil {
					return err
				}
			}
			op["module"], err = index.module(stringValue(op, "package"))
			if err != nil {
				return err
			}
		}
		if _, exists := op["id"]; !exists && op["op"] != "replaceFootprint" {
			if _, err := rand.Read(id[:]); err != nil {
				return err
			}
			id[6], id[8] = id[6]&15|64, id[8]&63|128
			h := hex.EncodeToString(id[:])
			op["id"] = h[:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
		}
	}
	return nil
}
