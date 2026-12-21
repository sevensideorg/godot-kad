"""Read-only, optional geometry workers. Board content arrives only as JSON."""
import base64
import hashlib
import io
import json
import math
import os
from pathlib import Path
import re
import sys


def regular(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size > 64 << 20:
        raise ValueError(f"Missing, linked or oversized file: {path.name}")
    return path


def plots(job):
    from gerbonara import GerberFile, ExcellonFile
    from resvg_py import svg_to_bytes
    from PIL import Image

    folder = Path(job["directory"]).resolve(strict=True)
    issues, layers, bounds, files = [], [], [], {}
    expected = job["expected"]
    base = Path(job["board"]).stem
    names = {base + "-" + layer.replace(".", "_") + ".gbr": layer
             for layer in expected["gerberLayers"]}
    for kind in ("PTH", "NPTH"):
        names[f"{base}-{kind}.drl"] = kind
    manifest = folder / "manifest.json"
    if manifest.exists():
        meta = json.loads(regular(manifest).read_bytes())
        for key, value in expected.items():
            if meta.get(key) != value:
                issues.append(f"Export mismatch: {key}")
        if meta.get("stale"):
            issues.append("Board changed during export")
        for item in meta["files"]:
            name = item["name"]
            path = folder / name
            if not path.resolve().is_relative_to(folder) or name in files:
                raise ValueError("Invalid manifest path or duplicate entry")
            files[name] = item["sha256"]
            if not path.is_file() or hashlib.sha256(regular(path).read_bytes()).hexdigest() != files[name]:
                issues.append("Missing or modified: " + name)
        for name in [*names, base + "-job.gbrjob", "drc.json"]:
            if name not in files:
                issues.append("Not in manifest: " + name)
        if meta.get("drc") is None:
            issues.append("KiCad DRC was not run")
        elif sum(meta["drc"].values()):
            issues.append(f"DRC findings: {sum(meta['drc'].values())}")
        issues.extend(meta.get("warnings", []))
    else:
        issues.append("No manifest. Revision, file integrity and DRC unverified.")
    job_file = folder / (base + "-job.gbrjob")
    if job_file.exists():
        specs = json.loads(regular(job_file).read_bytes())
        functions = {a["Path"]: a["FileFunction"] for a in specs["FilesAttributes"]}
        for name, expected_fn in job["copper"].items():
            if functions.get(name) != expected_fn:
                issues.append(f"Job layer mismatch: {name} should be {expected_fn}")
    report = folder / "drc.json"
    if report.exists():
        drc = json.loads(regular(report).read_bytes())
        if drc.get("source") != base + ".kicad_pcb" or drc.get("violations") != [] or drc.get("unconnected_items") != []:
            issues.append("Review the DRC report and unconnected items")
    for layer in ("F.Mask", "B.Mask", "Edge.Cuts"):
        if layer not in names.values():
            issues.append("Layer disabled: " + layer)
    paths = {p.name: p for p in folder.iterdir() if p.suffix.lower() in (".gbr", ".drl")}
    if not 0 < len(paths) <= 48:
        raise ValueError("Select a folder with 1–48 Gerber or Excellon files")
    for name in sorted(names.keys() - paths.keys()):
        issues.append("Missing plot: " + name)
    for name in sorted(paths, key=lambda n: (n.endswith(".drl"), n)):
        if name not in names:
            issues.append("Unexpected plot: " + name)
        try:
            reader = ExcellonFile if name.lower().endswith(".drl") else GerberFile
            layer = reader.open(regular(paths[name]))
            if name in job["copper"] and ",".join(layer.file_attrs.get(".FileFunction", ())) != job["copper"][name]:
                issues.append("Gerber copper layer mismatch: " + name)
            box = layer.bounding_box()
            if box:
                bounds.append(box)
            elif names.get(name) == "Edge.Cuts":
                issues.append("Empty board outline")
            layers.append((name, layer))
        except Exception as error:
            issues.append(f"Cannot parse {name}: {error}")
    if not bounds:
        issues.append("No readable plot geometry")
        return dict(layers=[dict(name=names.get(n, n), file=n, count=0) for n, _ in layers],
                    issues=issues, bounds=None)
    area = tuple(tuple(op(b[i][axis] for b in bounds) + (1 if i else -1)
                       for axis in (0, 1)) for i, op in enumerate((min, max)))
    span = [hi - lo for lo, hi in zip(*area)]
    if not 0 < max(span) < 5000:
        raise ValueError("Invalid plot extent")
    output = []
    for name, layer in layers:
        item = dict(name=names.get(name, name), file=name, count=len(layer.objects))
        if layer.objects:
            # Rasterize dark/clear polarity before applying the display colour.
            svg = layer.to_svg(force_bounds=area, bg="black", fg="white")
            png = svg_to_bytes(svg_string=str(svg), dpi=96, width=round(2048 * span[0]/max(span)))
            mask = Image.open(io.BytesIO(png)).convert("L")
            image = Image.new("RGBA", mask.size, "white")
            image.putalpha(mask)
            buffer = io.BytesIO()
            image.save(buffer, "PNG")
            item["png"] = base64.b64encode(buffer.getvalue()).decode()
        output.append(item)
    return dict(layers=output, issues=issues, bounds=area)


def model_path(name, root):
    def expand(match):
        key = match[1]
        if key == "KIPRJMOD":
            return str(root)
        if re.fullmatch(r"KICAD\d*_3DMODEL_DIR|KISYS3DMOD", key):
            return os.environ.get(key, match[0])
        return match[0]

    name = re.sub(r"\$\{(\w+)\}", expand, name)
    if name.replace("\\", "/").startswith("//") or "$" in name:
        raise ValueError("Unresolved or network model path")
    path = root / name
    if path.suffix.lower() == ".wrl":
        path = path.with_suffix(".step")
    if path.suffix.lower() not in (".step", ".stp"):
        raise ValueError("Expected STEP or STP")
    path = regular(path)
    manifest = path.with_name("part.json")
    if path.name == "model.step" and manifest.exists():
        asset = json.loads(regular(manifest).read_bytes())
        if not asset.get("solid") or hashlib.sha256(path.read_bytes()).hexdigest() != asset.get("stepHash"):
            raise ValueError("Unqualified or modified asset")
    return path


def mesh(shape):
    vertices, faces = shape.tessellate(0.04, 0.2)
    return dict(vertices=[[round(x, 5) for x in v.toTuple()] for v in vertices], faces=faces, conflict=False)


def models(job):
    import cadquery as cq

    cache, shapes, meshes = {}, [], {}
    issues, collisions = [], []
    root = Path(job["board"]).parent
    local = job.get("local", False)
    if not local and not job["thickness"]:
        raise ValueError("Set board thickness before checking interference")
    half = 0 if local else float(job["thickness"]) / 2e6
    triangles = 0
    for part in job["parts"]:
        if part["dnp"] and not local:
            continue
        ref = part["ref"]
        visual = part.get("visual", {})
        if visual.get("status") == "unresolved":
            issues.append(f"{ref}: {visual['reason']}")
            continue
        solids = []
        for spec in part.get("models", []):
            if spec["hidden"]:
                continue
            try:
                path = model_path(spec["path"], root)
                if path not in cache:
                    shape = cq.Compound.makeCompound(cq.importers.importStep(str(path)).vals())
                    if not shape.Solids() or not shape.isValid():
                        raise ValueError("No valid solid")
                    cache[path] = shape
                shape = cache[path]
                scale = list(map(float, spec.get("scale", (1, 1, 1))))
                if not all(math.isfinite(s) and 0 < s <= 1000 for s in scale):
                    raise ValueError("Invalid scale")
                if scale != [1, 1, 1]:
                    shape = shape.transformGeometry(cq.Matrix([[scale[i] if i == j else 0 for j in range(4)] for i in range(3)]))
                axes = [(1, 0, 0), (0, 1, 0), (0, 0, 1)]
                for axis, angle in zip(axes, spec.get("rotate", (0, 0, 0))):
                    if float(angle):
                        shape = shape.rotate((0, 0, 0), axis, -float(angle))
                shape = shape.translate(tuple(map(float, spec.get("offset", (0, 0, 0)))))
                if local:
                    solids.append(shape)
                    continue
                back = part["layer"] == "B.Cu"
                if back:
                    shape = shape.rotate((0, 0, 0), axes[0], 180)
                shape = shape.rotate((0, 0, 0), axes[2], float(part["angle"]))
                x, y = (float(n)/1e6 for n in part["position"])
                solids.append(shape.translate((x, -y, -half if back else half)))
            except Exception as error:
                issues.append(f"{ref}: {error}")
        if not solids:
            if not part.get("models"):
                issues.append(f"{ref}: no model")
            elif all(s["hidden"] for s in part["models"]):
                issues.append(f"{ref}: hidden")
            continue
        shape = cq.Compound.makeCompound(solids)
        meshes[part["id"]] = mesh(shape)
        triangles += len(meshes[part["id"]]["faces"])
        if triangles > 400000:
            raise ValueError("STEP preview exceeds 400,000 triangles")
        if not local:
            shapes.append((shape.BoundingBox(), shape, part))
    shapes.sort(key=lambda entry: entry[0].xmin)
    for i, (a, first, p) in enumerate(shapes):
        for b, second, q in shapes[i+1:]:
            if b.xmin >= a.xmax:
                break
            if a.ymax <= b.ymin or b.ymax <= a.ymin or a.zmax <= b.zmin or b.zmax <= a.zmin:
                continue
            try:
                volume = first.intersect(second).Volume()
                if volume > 1e-7:
                    collisions.append(dict(refs=[p["ref"], q["ref"]], volume=volume))
                    for part in (p, q):
                        meshes[part["id"]]["conflict"] = True
            except Exception as error:
                issues.append(f"{p['ref']} / {q['ref']} unchecked: {error}")
    return dict(meshes=meshes, collisions=collisions, issues=issues)


try:
    job = json.load(sys.stdin.buffer)
    result = build_asset(job) if "spec" in job else models(job) if "parts" in job else plots(job)
    print(json.dumps(result, allow_nan=False, separators=(",", ":")))
except ImportError as error:
    print(json.dumps({"error": f"{error}. Install review-requirements.txt and set PCB_REVIEW_PYTHON."}))
except Exception as error:
    print(json.dumps({"error": str(error)[:1024]}))
