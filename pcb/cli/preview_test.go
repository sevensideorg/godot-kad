package main

import (
	"bytes"
	"os"
	"testing"
)

func TestPreviewGeometry(t *testing.T) {
	board, original, run := boardFixture(t)
	source := bytes.Replace(original, []byte("(thickness 1.6)"), []byte("(thickness 0.8)"), 1)
	source = bytes.Replace(source, []byte("(drill 1)"), []byte("(drill oval 0.7 1)"), 1)
	source = bytes.Replace(source, []byte("(gr_rect"), []byte(`(gr_circle (center 35 2) (end 36 2) (layer "Edge.Cuts"))
	(gr_arc (start 1 0) (mid 2 1) (end 1 2) (layer "Edge.Cuts"))
	(arc (start 2 1) (mid 3 2) (end 2 3) (width 0.2) (layer "B.Cu") (net 2))
	(gr_rect`), 1)
	if err := os.WriteFile(board, source, 0600); err != nil {
		t.Fatal(err)
	}
	data := run(0, nil, "inspect")["data"].(obj)
	geometry := data["preview3D"].(obj)
	edges := geometry["edges"].([]any)
	if geometry["thickness"] != "800000" || geometry["incomplete"] != false || len(edges) != 3 || edges[0].(obj)["points"].([]any)[1].([]any)[0] != "36000000" || edges[1].(obj)["kind"] != "gr_arc" {
		t.Fatal(geometry)
	}
	arc := geometry["arcs"].([]any)[0].(obj)
	if arc["width"] != "200000" || arc["layer"] != "B.Cu" || arc["net"] != "2" || arc["points"].([]any)[1].([]any)[1] != "2000000" {
		t.Fatal(arc)
	}
	round, slots := 0, 0
	for _, fp := range data["footprints"].([]any) {
		for _, pad := range fp.(obj)["pads"].([]any) {
			if hole, ok := pad.(obj)["drillSize"].([]any); ok {
				if hole[0] == "700000" && hole[1] == "1000000" {
					slots++
				}
				if hole[0] == "1000000" && hole[1] == "1000000" {
					round++
				}
			}
		}
	}
	if slots != 1 || round != 53 {
		t.Fatalf("slots=%d round=%d", slots, round)
	}
	if got, err := os.ReadFile(board); err != nil || !bytes.Equal(got, source) {
		t.Fatal("preview inspection changed the source")
	}
}
