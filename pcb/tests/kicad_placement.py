"""Optional interoperability check using KiCad 9's pcbnew as an independent editor."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

import pcbnew as k

ROOT = Path(__file__).resolve().parents[1]
CLI = os.environ.get("PCB_CLI", str(ROOT / "out" / "pcb"))


def xy(point):
    return point.x, point.y


def text_state(item):
    return (xy(item.GetPosition()), item.GetLayer(), item.GetTextAngleDegrees() % 360,
            item.IsMirrored(), item.GetHorizJustify(), item.GetVertJustify())


def check(fp, expected):
    assert fp.IsLocked() == expected.IsLocked()
    assert fp.GetLayer() == expected.GetLayer()
    assert xy(fp.GetPosition()) == xy(expected.GetPosition())
    assert fp.GetOrientationDegrees() % 360 == expected.GetOrientationDegrees() % 360
    for a, b in zip(fp.Pads(), expected.Pads(), strict=True):
        assert a.GetNumber() == b.GetNumber() and a.GetNetname() == b.GetNetname()
        assert a.GetLayerSet().FmtHex() == b.GetLayerSet().FmtHex()
        assert a.GetOrientationDegrees() % 360 == b.GetOrientationDegrees() % 360
        assert xy(a.GetPosition()) == xy(b.GetPosition())
    for a, b in [(fp.Reference(), expected.Reference()), (fp.Value(), expected.Value()),
                 *zip(fp.GraphicalItems(), expected.GraphicalItems(), strict=True)]:
        if isinstance(a, k.PCB_SHAPE):
            assert a.GetLayer() == b.GetLayer()
            assert xy(a.GetStart()) == xy(b.GetStart()) and xy(a.GetEnd()) == xy(b.GetEnd())
        else:
            assert text_state(a) == text_state(b), (text_state(a), text_state(b))


def run(path, ref, steps):
    def cli(*args, data=None):
        proc = subprocess.run([CLI, "--board", str(path), "--json", *args],
                              text=True, input=json.dumps(data), capture_output=True)
        assert proc.returncode == 0, (proc.stderr, proc.stdout[:400])
        return json.loads(proc.stdout)

    expected = k.LoadBoard(str(path))
    fp = expected.FindFootprintByReference(ref)
    uid = cli("query", "--filter", ref)["data"]["items"][0]["id"]
    for rev, step in enumerate(steps):
        op = {"id": uid}
        if isinstance(step, int):
            fp.Rotate(fp.GetPosition(), k.EDA_ANGLE(step, k.DEGREES_T))
            op.update(op="rotate", degrees=str(step))
        elif step == "flip":
            fp.Flip(fp.GetPosition(), k.FLIP_DIRECTION_LEFT_RIGHT)
            op.update(op=step)
        else:
            fp.SetLocked(step == "lock")
            op.update(op=step)
        plan = cli("plan", "--input", "-", data={"baseRevision": rev, "operations": [op]})
        cli("apply", "--input", "-", data=plan["data"]["plan"])
        cli("save", "--revision", str(rev + 1))
        actual = k.LoadBoard(str(path))
        print(ref, step, "revision", rev + 1)
        check(actual.FindFootprintByReference(ref), fp)


def check_arrangement(path):
    def cli(*args, data=None):
        proc = subprocess.run([CLI, "--board", str(path), "--json", *args],
                              text=True, input=json.dumps(data), capture_output=True)
        assert proc.returncode == 0, (proc.stderr, proc.stdout[:400])
        return json.loads(proc.stdout)["data"]

    expected = k.LoadBoard(str(path))
    ids = {p["ref"]: p["id"] for p in cli("inspect")["footprints"]}
    group = [ids["U3"], ids["U1"], ids["U2"]]
    # Targets in integer nanometres in reference order U1, U2, U3.
    steps = [
        (dict(op="align", axis="y", pivotId=ids["U1"]),
         [(36000000, 20000000), (18000000, 20000000), (53000000, 20000000)]),
        (dict(op="distribute", axis="x"),
         [(35500000, 20000000), (18000000, 20000000), (53000000, 20000000)]),
        (dict(op="distribute", axis="x", pivotId=ids["U1"], pitch="15.000001mm"),
         [(35500000, 20000000), (20499999, 20000000), (50500001, 20000000)]),
        (dict(op="translate", dx="1nm", dy="-1nm"),
         [(35500001, 19999999), (20500000, 19999999), (50500002, 19999999)]),
    ]
    for rev, (op, coords) in enumerate(steps):
        plan = cli("plan", "--input", "-", data={"baseRevision": rev, "operations": [dict(op, ids=group)]})
        cli("apply", "--input", "-", data=plan["plan"])
        cli("save", "--revision", str(rev + 1))
        actual = k.LoadBoard(str(path))
        for ref, coord in zip(("U1", "U2", "U3"), coords, strict=True):
            part = expected.FindFootprintByReference(ref)
            part.SetPosition(k.VECTOR2I(*coord))
            check(actual.FindFootprintByReference(ref), part)
        print("Group", op["op"], "revision", rev + 1)



with tempfile.TemporaryDirectory() as folder:
    base = (ROOT / "tests/fixtures/orbit.kicad_pcb").read_text()
    group_board = Path(folder) / "arrange.kicad_pcb"
    group_board.write_text(base)
    check_arrangement(group_board)
    # Exercise asymmetric local coordinates and non-parallel text/pad angles.
    extra = """(at 18 12 30)
    (fp_line (start 0 2) (end 3 4) (stroke (width 0.1) (type default)) (layer "F.SilkS"))
    (fp_text user "hi" (at 1 2 45) (layer "F.SilkS") (effects (font (size 1 1)) (justify left top)))"""
    source = base.replace("(at 18 12)", extra).replace("(at -1.5 -1)", "(at -1.5 -1 45)", 1)
    source = source.replace('"Reference" "U2" (at 0 -2)', '"Reference" "U2" (at 1 -2 15)')
    for ref, steps in [("U2", [90, "flip", "lock", "unlock", -90, "flip"]),
                       ("J2", ["flip", 90, "flip", -90]), ("J1", ["unlock", "lock"])]:
        board = Path(folder) / (ref + ".kicad_pcb")
        board.write_text(source)
        run(board, ref, steps)
    # Start a fresh session on a back-side footprint serialized by KiCad.
    back = Path(folder) / "back.kicad_pcb"
    b = k.LoadBoard(str(board))
    part = b.FindFootprintByReference("U2")
    part.Flip(part.GetPosition(), k.FLIP_DIRECTION_LEFT_RIGHT)
    k.SaveBoard(str(back), b)
    run(back, "U2", ["flip", 90, -90, "flip"])
    template = Path("/usr/share/kicad/template/Arduino_Uno/Arduino_Uno.kicad_pcb")
    if template.exists():
        uno = Path(folder) / "uno.kicad_pcb"
        k.SaveBoard(str(uno), k.LoadBoard(str(template)))
        run(uno, "J1", ["unlock", 90, "flip", -90, "flip", "lock"])
print("KiCad placement comparison passed")
