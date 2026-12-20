"""Optional independent KiCad 9 readback of edited tracks and through vias."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

import pcbnew as k

ROOT = Path(__file__).resolve().parents[1]
CLI = os.environ.get("PCB_CLI", str(ROOT / "out" / "pcb"))


def xy(p):
    return p.x, p.y


def read(path):
    board = k.LoadBoard(str(path))
    items = {}
    for track in board.GetTracks():
        uid = track.m_Uuid.AsString()
        assert uid not in items
        if isinstance(track, k.PCB_VIA):
            items[uid] = (track.GetNetname(), xy(track.GetPosition()), track.GetWidth(k.F_Cu),
                          track.GetDrillValue(), track.TopLayer(), track.BottomLayer())
        else:
            items[uid] = (track.GetNetname(), xy(track.GetStart()), xy(track.GetEnd()),
                          track.GetWidth(), track.GetLayer())
    return items


def run(path):
    def cli(*args, payload=None):
        p = subprocess.run([CLI, "--json", "--board", str(path), *args], text=True,
                           input=json.dumps(payload), capture_output=True)
        assert p.returncode == 0, (p.stderr, p.stdout[:500])
        return json.loads(p.stdout)

    def apply(ops):
        rev = cli("history")["revision"]
        plan = cli("plan", "--input", "-", payload={"baseRevision": rev, "operations": ops})["data"]["plan"]
        cli("apply", "--input", "-", payload=plan)
        cli("save", "--revision", str(rev + 1))
        return plan

    original = path.read_bytes()
    expected = read(path)
    net = next(n["id"] for n in cli("inspect")["data"]["nets"] if n["name"] == "+3V3")
    plan = apply([
        dict(op="addTrack", net=net, layer="F.Cu", width="0.25mm",
             start=["6.000001mm", "7mm"], end=["12mm", "7mm"]),
        dict(op="addVia", net=net, position=["12mm", "7mm"], size="0.7mm", drill="0.3mm"),
        dict(op="addTrack", net=net, layer="B.Cu", width="0.22mm",
             start=["12mm", "7mm"], end=["15mm", "10mm"]),
    ])
    a, v, b = [item["id"] for item in plan["operations"]]
    expected[a] = ("+3V3", (6000001, 7000000), (12000000, 7000000), 250000, k.F_Cu)
    expected[v] = ("+3V3", (12000000, 7000000), 700000, 300000, k.F_Cu, k.B_Cu)
    expected[b] = ("+3V3", (12000000, 7000000), (15000000, 10000000), 220000, k.B_Cu)
    assert read(path) == expected, "new route mismatch"
    # Reopen under another path. These objects must now be edited as original tokens.
    before_edit = path.read_bytes()
    path = path.with_name("reopened.kicad_pcb")
    path.write_bytes(before_edit)
    edit = apply([
        dict(op="updateTrack", id=a, width="330000nm", end=["12mm", "8mm"]),
        dict(op="updateVia", id=v, size="0.8mm", drill="0.4mm", position=["12mm", "8mm"]),
        dict(op="updateTrack", id=b, start=["12mm", "8mm"], layer="F.Cu"),
    ])
    expected[a] = ("+3V3", (6000001, 7000000), (12000000, 8000000), 330000, k.F_Cu)
    expected[v] = ("+3V3", (12000000, 8000000), 800000, 400000, k.F_Cu, k.B_Cu)
    expected[b] = ("+3V3", (12000000, 8000000), (15000000, 10000000), 220000, k.F_Cu)
    assert read(path) == expected, "updated route mismatch"
    delete = apply([dict(op="deleteTrack", id=a), dict(op="deleteVia", id=v), dict(op="deleteTrack", id=b)])
    for uid in [a, v, b]:
        del expected[uid]
    assert read(path) == expected, "delete mismatch"
    for rev, tx in [(2, delete), (3, edit)]:
        cli("undo", "--revision", str(rev), "--transaction", tx["transaction"])
    cli("save", "--revision", "4")
    assert path.read_bytes() == before_edit
    path = path.with_name("source.kicad_pcb")
    cli("undo", "--revision", "1", "--transaction", plan["transaction"])
    cli("save", "--revision", "2")
    assert path.read_bytes() == original
    print("KiCad routing comparison passed", len(expected), "original copper items")


fixture = ROOT / "tests" / "fixtures" / "orbit.kicad_pcb"
for normalized in [False, True]:
    with tempfile.TemporaryDirectory() as directory:
        source = Path(directory) / "source.kicad_pcb"
        if normalized:
            k.SaveBoard(str(source), k.LoadBoard(str(fixture)))
        else:
            source.write_bytes(fixture.read_bytes())
        run(source)
