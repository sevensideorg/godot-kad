extends RefCounted

# Millimetre grid shared by visibility, picking and snapping. Store the source
# indices so overlapping items keep board order, including across cell edges.
const CELL := 10.0
var items := []
var cells := {}
var large := []

static func cell(p: Vector2) -> Vector2i:
	return Vector2i((p/CELL).floor())

func add(item: Dictionary, bounds: Rect2) -> void:
	var i := items.size()
	items.append(item)
	var lo := cell(bounds.position)
	var hi := cell(bounds.end)
	if (hi.x-lo.x+1)*(hi.y-lo.y+1)>256:
		large.append(i)
		return
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			cells.get_or_add(Vector2i(x,y),[]).append(i)

func query(area: Rect2) -> Array:
	var lo := cell(area.position)
	var hi := cell(area.end)
	if (hi.x-lo.x+1)*(hi.y-lo.y+1)>=cells.size(): return items
	var found := {}
	for i in large: found[i]=true
	for x in range(lo.x,hi.x+1):
		for y in range(lo.y,hi.y+1):
			for i in cells.get(Vector2i(x,y),[]): found[i]=true
	var indices := found.keys()
	indices.sort()
	var result := []
	for i in indices: result.append(items[i])
	return result
