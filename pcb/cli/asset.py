"""Local geometry in footprint mm (+Y down). STEP uses +Y up and +Z out."""


def require(ok, why):
    if not ok:
        raise ValueError(why)


def vector(values, n, positive=False):
    require(len(values) == n and all(type(v) in (int, float) and math.isfinite(v)
            and abs(v) <= 1000 and (not positive or v > 0) for v in values), "Invalid dimensions")
    return values


def evidence(source, root):
    kind = source["kind"]
    require(kind in ("step", "obj", "drawing", "measurement", "photo", "name") and source["reference"].strip(),
            "Expected a source kind and citation")
    if kind not in ("step", "obj", "photo"):
        return
    path = regular(root / source["file"])
    source["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    if kind == "obj":
        require(path.suffix.lower() == ".obj", "Expected OBJ")
        return path
    if kind == "step":
        require(path.suffix.lower() in (".stp", ".step"), "Expected STEP or STP")
        return path
    from PIL import Image
    with Image.open(path) as image:
        require(image.format in ("PNG", "JPEG") and image.width * image.height <= 40000000, "Expected a PNG or JPEG")
        image.verify()
        source["sizePx"] = image.size
    source.pop("mmPerPixel", None)
    if "referencePx" in source:
        a, b = source["referencePx"]
        require(len(a) == len(b) == 2 and all(0 <= p[i] <= image.size[i] for p in (a, b) for i in (0, 1)) and math.dist(a, b) >= 1, "Invalid scale endpoints")
        source["mmPerPixel"] = vector([source["lengthMm"]], 1, True)[0] / math.dist(a, b)


def primitives(cq, rows, source):
    require(0 < len(rows) <= 128, "Expected 1–128 shape rows")
    count = 0
    for row in rows:
        kinds = set(row) & {"box", "cylinder", "polygon", "boundsPx"}
        require(len(kinds) == 1, "Choose one of box, cylinder, polygon or boundsPx")
        kind = kinds.pop()
        require(set(row) <= {kind, "at", "height", "holes", "count", "pitch", "material"}, "Unknown shape property")
        material = row.get("material", "body")
        require(material in ("body", "ceramic", "steel", "gold", "lens"), "Unknown material")
        x, y, z = vector(row.get("at", [0, 0, 0]), 3)
        shape = cq.Workplane("XY")
        if kind == "box":
            w, d, h = vector(row[kind], 3, True)
            shape = shape.box(w, d, h, centered=(True, True, False))
        else:
            h, = vector([row["height"]], 1, True)
            if kind == "boundsPx":
                require(source["kind"] == "photo" and "referencePx" in source, "Photo box requires a scale")
                a, b, c, d = row[kind]
                width, height = source["sizePx"]
                require(0 <= a < c <= width and 0 <= b < d <= height, "Shape outside photo")
                ox, oy = source["originPx"]
                k = source["mmPerPixel"]
                x, y, z = vector([((a+c)/2-ox)*k, ((b+d)/2-oy)*k, z], 3)
                w, depth = vector([(c-a)*k, (d-b)*k], 2, True)
                shape = shape.box(w, depth, h, centered=(True, True, False))
            elif kind == "cylinder":
                shape = shape.circle(vector([row[kind]], 1, True)[0]/2).extrude(h)
            else:
                require(3 <= len(row[kind]) <= 128, "Invalid polygon")
                shape = shape.polyline([(u, -v) for u, v in (vector(p, 2) for p in row[kind])]).close().extrude(h)
        holes = row.get("holes", [])
        require(len(holes) <= 64, "Too many holes")
        for u, v, diameter in (vector(p, 3) for p in holes):
            require(diameter > 0, "Invalid hole diameter")
            shape = shape.cut(cq.Workplane("XY").center(u, -v).circle(diameter/2).extrude(h))
        n = row.get("count", 1)
        count += n
        require(type(n) is int and n > 0 and count <= 512, "Invalid array count")
        dx, dy = vector(row.get("pitch", [0, 0]), 2)
        require(n == 1 or dx or dy, "Missing pitch")
        for i in range(n):
            yield material, shape.val().translate((x+i*dx, -y-i*dy, z))


def build_asset(job):
    import cadquery as cq
    spec, dest = job["spec"], Path(job["dest"])
    require(spec["units"] == "mm" and spec["license"].strip(), "Specify mm and usage terms")
    require(spec["origin"] == "footprint" and spec["pin1"].strip(), "Specify the footprint origin and pin 1")
    require(0 < spec["toleranceMm"] <= 0.25, "Tolerance must be within (0, 0.25] mm")
    require(len(spec["pads"]) <= 1024, "Too many pins")
    if "opening" in spec or "edgeMm" in spec:
        require(spec.get("opening") in ("+X", "-X", "+Y", "-Y") and 0 <= spec["edgeMm"] <= 1000,
                "Specify opening and edge distance from footprint origin")
    for number, x, y in spec["pads"]:
        require(isinstance(number, str), "Use string pad numbers")
        vector([x, y], 2)
    source = spec["source"]
    path = evidence(source, Path(job["base"]))
    require(isinstance(spec["confirmed"], list), "List confirmed measurements")
    confirmed = set(spec["confirmed"])
    require(isinstance(spec["estimated"], list), "List all estimates")
    qualified = (source["kind"] in ("step", "measurement", "drawing") and not spec["estimated"]
                 and {"body", "height", "origin", "pads"} <= confirmed and bool(spec["pads"]))
    if source["kind"] == "obj":
        require("shapes" not in spec, "Choose OBJ or shapes")
        vertices, faces = [], []
        for line in path.read_text(encoding="utf-8").splitlines():
            fields = line.split()
            if not fields or fields[0].startswith("#"):
                continue
            if fields[0] == "v":
                vertices.append(vector([float(v) for v in fields[1:]], 3))
            elif fields[0] == "f":
                require(len(fields) == 4, "OBJ requires triangular faces")
                face = [int(v.split("/")[0]) - 1 for v in fields[1:]]
                require(all(0 <= v < len(vertices) for v in face), "Invalid OBJ face")
                faces.append(face)
            else:
                require(fields[0] in ("o", "g", "s", "vn", "vt", "usemtl", "mtllib"), "Unsupported OBJ statement")
        require(vertices and 0 < len(faces) <= 80000 and len(vertices) <= 240000, "Invalid OBJ mesh size")
        meshdata = [dict(material="steel", vertices=vertices, faces=faces)]
        data = json.dumps(meshdata, allow_nan=False, separators=(",", ":")).encode()
        require(len(data) < 8 << 20, "Mesh exceeds 8 MiB")
        (dest / "mesh.json").write_bytes(data)
        result = dict(spec=spec, solid=False, meshHash=hashlib.sha256(data).hexdigest(),
                      warnings=["OBJ uses mm / Z-up and a neutral material. Solid and material mapping unverified."])
        (dest / "part.json").write_text(json.dumps(result, indent=2), encoding="utf-8")
        return result
    if path:
        require("shapes" not in spec, "Choose STEP or shapes")
        groups = {"steel": cq.importers.importStep(str(path)).vals()}
    else:
        groups = {}
        for material, shape in primitives(cq, spec["shapes"], source):
            groups.setdefault(material, []).append(shape)
    parts = [cq.Compound.makeCompound(group) for group in groups.values()]
    solid = cq.Compound.makeCompound(parts)
    require(solid.Solids() and solid.isValid() and all(s.Volume() > 0 for s in parts), "No valid solid")
    box = solid.BoundingBox()
    bounds = [box.xmin, -box.ymax, box.zmin, box.xmax, -box.ymin, box.zmax]
    vector(bounds, 6)
    meshes = [dict(material=m, **mesh(s)) for m, s in zip(groups, parts)]
    require(sum(len(m["faces"]) for m in meshes) <= 80000, "Asset exceeds 80,000 triangles")
    data = json.dumps(meshes, separators=(",", ":"), allow_nan=False).encode()
    require(len(data) < 8 << 20, "Mesh exceeds 8 MiB")
    (dest / "mesh.json").write_bytes(data)
    result = dict(spec=spec, boundsMm=bounds, solid=bool(qualified), meshHash=hashlib.sha256(data).hexdigest())
    if qualified:
        step = dest / "model.step"
        if path:
            step.write_bytes(path.read_bytes())
        else:
            cq.exporters.export(solid, str(step))
        result["stepHash"] = hashlib.sha256(step.read_bytes()).hexdigest()
    (dest / "part.json").write_text(json.dumps(result, indent=2, allow_nan=False), encoding="utf-8")
    return result
