package main

import (
	"bytes"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

const geometryID = "a1000000-0000-4000-8000-000000000000"

func geometryFixture(t *testing.T) (string, []byte, func(int, any, ...string) obj) {
	t.Helper()
	board, original, run := boardFixture(t)
	b, e := os.ReadFile("../tests/fixtures/Geometry.kicad_mod")
	if e != nil {
		t.Fatal(e)
	}
	module := strings.Replace(string(b), `(layer "F.Cu")`, `(layer "F.Cu") (at 12 14 30) (uuid "`+geometryID+`")`, 1)
	original = append(bytes.TrimSuffix(bytes.TrimSpace(original), []byte(")")), []byte("\n"+module+"\n)\n")...)
	if e = os.WriteFile(board, original, 0600); e != nil {
		t.Fatal(e)
	}
	return board, original, run
}

func geometryPart(t *testing.T, r obj) obj {
	t.Helper()
	for _, v := range r["data"].(obj)["footprints"].([]any) {
		p := v.(obj)
		if p["id"] == geometryID {
			return p
		}
	}
	t.Fatal("missing geometry fixture")
	return nil
}

func TestGeometryCapabilities(t *testing.T) {
	board, _, run := geometryFixture(t)
	snap := run(0, nil, "inspect")
	fp := geometryPart(t, snap)
	caps := fp["capabilities"].(obj)
	for _, op := range []string{"move", "rotate", "flip", "render", "save"} {
		if caps[op].(obj)["supported"] != true {
			t.Fatal(op, caps)
		}
	}
	if fp["editable"] != false || fp["movable"] != true || caps["internalDrc"].(obj)["supported"] != false {
		t.Fatal(fp)
	}
	profiles := snap["data"].(obj)["geometryProfiles"].(obj)
	pads := fp["pads"].([]any)
	custom := profiles[pads[0].(obj)["geometryRef"].(string)].(obj)
	if custom["complete"] != true || len(custom["copper"].([]any)) != 6 || custom["bounds"] == nil {
		t.Fatal(custom)
	}
	if len(fp["geometryIssues"].([]any)) != 0 || len(fp["texts"].([]any)) != 1 {
		t.Fatal(fp)
	}
	// Queries expose support without silently skipping the custom copper.
	run(5, nil, "drc", "--engine", "internal")
	geometryOracle(t, board, snap)
}

func TestRigidGeometry(t *testing.T) {
	board, original, run := geometryFixture(t)
	dir := t.TempDir()
	baseline := filepath.Join(dir, "before.kicad_pcb")
	if e := os.WriteFile(baseline, original, 0600); e != nil {
		t.Fatal(e)
	}
	transactions := []string{}
	rev := 0
	for _, op := range []obj{{"op": "move", "dx": "1mm", "dy": "-2mm"}, {"op": "rotate", "degrees": "90"}, {"op": "flip"}, {"op": "lock"}, {"op": "unlock"}, {"op": "rotate", "degrees": "90"}, {"op": "rotate", "degrees": "90"}, {"op": "rotate", "degrees": "90"}, {"op": "rotate", "degrees": "90"}, {"op": "flip"}, {"op": "flip"}} {
		op["id"] = geometryID
		plan := run(0, obj{"baseRevision": rev, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"].(obj)
		run(0, plan, "apply", "--input", "-")
		rev++
		run(0, nil, "save", "--revision", fmt.Sprint(rev))
		transactions = append(transactions, plan["transaction"].(string))
		fp := geometryPart(t, run(0, nil, "inspect"))
		if fp["movable"] != (op["op"] != "lock") {
			t.Fatal(fp["capabilities"])
		}
	}
	run(0, nil, "save", "--revision", fmt.Sprint(rev))
	geometryOracle(t, board, run(0, nil, "inspect"))
	if python := zonePython(); python != "" {
		code := `import pcbnew as k,sys
a=k.LoadBoard(sys.argv[1]).FindFootprintByReference("U99")
b=k.LoadBoard(sys.argv[2]).FindFootprintByReference("U99")
a.Move(k.VECTOR2I(1000000,-2000000))
a.Rotate(a.GetPosition(),k.EDA_ANGLE(90,k.DEGREES_T))
a.Flip(a.GetPosition(),k.FLIP_DIRECTION_LEFT_RIGHT)
assert a.GetPosition()==b.GetPosition() and a.GetLayer()==b.GetLayer()
for x,y in zip(a.Pads(),b.Pads(),strict=True):
 assert x.GetNumber()==y.GetNumber() and x.GetNetname()==y.GetNetname()
 assert x.GetPosition()==y.GetPosition()
 assert x.GetOffset()==y.GetOffset(),(x.GetOffset(),y.GetOffset())
 assert x.GetDrillSize()==y.GetDrillSize()
 if x.GetAttribute()!=k.PAD_ATTRIB_NPTH:
  px=x.GetEffectivePolygon(k.B_Cu).BBox();py=y.GetEffectivePolygon(k.B_Cu).BBox()
  for getter in ['GetX','GetY','GetWidth','GetHeight']:
   assert abs(getattr(px,getter)()-getattr(py,getter)())<=2,(getter,px,py)
for x,y in zip(a.GraphicalItems(),b.GraphicalItems(),strict=True):
 assert x.GetLayer()==y.GetLayer()
 if isinstance(x,k.PCB_SHAPE):assert x.GetStart()==y.GetStart() and x.GetEnd()==y.GetEnd()
 else:assert x.GetPosition()==y.GetPosition() and abs(x.GetTextAngleDegrees()-y.GetTextAngleDegrees())<1e-6
assert len(a.Models())==len(b.Models())==1
assert a.Models()[0].m_Offset==b.Models()[0].m_Offset
`
		if out, e := exec.Command(python, "-I", "-c", code, baseline, board).CombinedOutput(); e != nil {
			t.Fatalf("KiCad rigid transform: %v %s", e, out)
		}
	}
	for i := len(transactions) - 1; i >= 0; i-- {
		run(0, nil, "undo", "--revision", fmt.Sprint(rev), "--transaction", transactions[i])
		rev++
	}
	run(0, nil, "save", "--revision", fmt.Sprint(rev))
	restored, e := os.ReadFile(board)
	if e != nil || !bytes.Equal(restored, original) {
		t.Fatal("geometry undo changed original bytes", e)
	}
}

func TestGeometryPartialSupport(t *testing.T) {
	board, source, run := geometryFixture(t)
	source = bytes.Replace(source, []byte(`(roundrect_rratio 0.2)`), []byte(`(roundrect_rratio 0.2) (padstack (mode custom))`), 1)
	os.WriteFile(board, source, 0600)
	fp := geometryPart(t, run(0, nil, "inspect"))
	caps := fp["capabilities"].(obj)
	if fp["movable"] != true || caps["render"].(obj)["supported"] != false || caps["rotate"].(obj)["supported"] != false || len(fp["geometryIssues"].([]any)) == 0 {
		t.Fatal(caps)
	}
	run(5, obj{"baseRevision": 0, "operations": []obj{{"op": "rotate", "id": geometryID, "degrees": "90"}}}, "plan", "--input", "-")
	run(0, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": geometryID, "dx": "1mm", "dy": "0mm"}}}, "plan", "--input", "-")
	t.Run("copper artwork", func(t *testing.T) {
		board, source, run := boardFixture(t)
		source = bytes.Replace(source, []byte(`(property "Reference"`), []byte(`(fp_poly (pts (xy 0 0) (xy 1 0) (xy 0 1)) (stroke (width 0) (type default)) (fill solid) (layer "F.Cu")) (property "Reference"`), 1)
		if e := os.WriteFile(board, source, 0600); e != nil {
			t.Fatal(e)
		}
		snap := run(0, nil, "inspect")
		fp := snap["data"].(obj)["footprints"].([]any)[0].(obj)
		if fp["capabilities"].(obj)["internalDrc"].(obj)["supported"] != false || fp["movable"] != true {
			t.Fatal(fp)
		}
		run(5, nil, "drc", "--engine", "internal")
	})

}

func TestFootprintGroups(t *testing.T) {
	_, source, run := geometryFixture(t)
	var other string
	snap := run(0, nil, "inspect")
	for _, v := range snap["data"].(obj)["footprints"].([]any) {
		p := v.(obj)
		if p["id"] != geometryID && p["locked"] == false && p["movable"] == true {
			other = p["id"].(string)
			break
		}
	}
	if other == "" {
		t.Fatal("no group peer")
	}
	// Use another path to avoid reusing the session opened above.
	groupID := "a1000000-0000-4000-8000-000000000099"
	group := fmt.Sprintf("(group \"Parts\" (uuid %q) (members %q %q))", groupID, geometryID, other)
	withGroup := append(bytes.TrimSuffix(bytes.TrimSpace(source), []byte(")")), []byte("\n"+group+")\n")...)
	second, _, groupRun := boardFixture(t)
	if e := os.WriteFile(second, withGroup, 0600); e != nil {
		t.Fatal(e)
	}
	groupRun(5, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": geometryID, "dx": "1mm", "dy": "0mm"}}}, "plan", "--input", "-")
	plan := groupRun(0, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": groupID, "dx": "1mm", "dy": "0mm"}}}, "plan", "--input", "-")["data"].(obj)["plan"]
	groupRun(0, plan, "apply", "--input", "-")
	groupRun(0, nil, "save", "--revision", "1")
	geometryPart(t, groupRun(0, nil, "inspect"))
	for rev, op := range []obj{{"op": "rotate", "degrees": "90"}, {"op": "flip"}, {"op": "flip"}, {"op": "rotate", "degrees": "-90"}, {"op": "lock"}, {"op": "unlock"}} {
		op["id"] = groupID
		p := groupRun(0, obj{"baseRevision": rev + 1, "operations": []obj{op}}, "plan", "--input", "-")["data"].(obj)["plan"]
		groupRun(0, p, "apply", "--input", "-")
		groupRun(0, nil, "save", "--revision", fmt.Sprint(rev+2))
	}
	unknown, _, unknownRun := boardFixture(t)
	mixed := bytes.Replace(withGroup, []byte(fmt.Sprintf("%q %q", geometryID, other)), []byte(fmt.Sprintf("%q %q", geometryID, "unknown-member")), 1)
	if e := os.WriteFile(unknown, mixed, 0600); e != nil {
		t.Fatal(e)
	}
	bad := geometryPart(t, unknownRun(0, nil, "inspect"))
	if bad["movable"] != false || bad["lockable"] != false {
		t.Fatal("mixed group enabled", bad)
	}
	unknownRun(5, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": geometryID, "dx": "1mm", "dy": "0mm"}}}, "plan", "--input", "-")
	unknownRun(0, obj{"baseRevision": 0, "operations": []obj{{"op": "move", "id": other, "dx": "1mm", "dy": "0mm"}}}, "plan", "--input", "-")
}

// KiCad independently tessellates the saved copper at 100 nm. Comparing world
// bounds at 400 nm catches origin, mirror and offset errors without PNG goldens.
func geometryOracle(t *testing.T, board string, snapshot obj) {
	t.Helper()
	python := zonePython()
	if python == "" {
		t.Skip("KiCad Python unavailable")
	}
	path := filepath.Join(t.TempDir(), "geometry.json")
	if e := writeJSON(path, snapshot); e != nil {
		t.Fatal(e)
	}
	code := `import pcbnew as k,json,math,sys
j=json.load(open(sys.argv[2]))['data']
fp=next(f for f in j['footprints'] if f['ref']=='U99')
b=k.LoadBoard(sys.argv[1]);b.GetDesignSettings().m_MaxError=100
native=b.FindFootprintByReference('U99')
def rot(p,a):
 a=math.radians(float(a));x,y=map(float,p)
 return x*math.cos(a)+y*math.sin(a),y*math.cos(a)-x*math.sin(a)
for p in fp['pads']:
 q=next(q for q in native.Pads() if q.GetNumber()==p['number'])
 profile=j['geometryProfiles'][p['geometryRef']]
 if profile['holes']:
  points=profile['holes'][0]['points']
  for axis,size in enumerate([q.GetDrillSize().x,q.GetDrillSize().y]):
   values=[int(v[axis]) for v in points]
   assert min(values)==-size/2 and max(values)==size/2,'drill must stay at pad position'
 if p['kind']=='np_thru_hole':continue
 q.SetDirty();q.BuildEffectivePolygon()
 layer=k.F_Cu if 'F.Cu' in p['layers'] else k.B_Cu
 if '*.Cu' in p['layers']:layer=k.F_Cu
 box=q.GetEffectivePolygon(layer).BBox()
 loc=rot(p['local'],fp['angle'])
 center=[float(fp['position'][i])+loc[i] for i in range(2)]
 lo=[math.inf]*2;hi=[-math.inf]*2
 for e in profile['copper']:
  radius=float(e['width'])/2
  for v in e['points']:
   point=[float(v[0]),float(v[1])*(-1 if p['geometryMirrored'] else 1)]
   world=rot(point,p['angle'])
   for axis in range(2):
    lo[axis]=min(lo[axis],center[axis]+world[axis]-radius)
    hi[axis]=max(hi[axis],center[axis]+world[axis]+radius)
 actual=[box.GetX(),box.GetY(),box.GetRight(),box.GetBottom()]
 assert max(abs(a-c) for a,c in zip(lo+hi,actual))<=400,(p['number'],lo+hi,actual)
`
	if out, e := exec.Command(python, "-I", "-c", code, board, path).CombinedOutput(); e != nil {
		t.Fatalf("KiCad shared geometry: %v %s", e, out)
	}
}
