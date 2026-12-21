#pragma once
#include "zones.hpp"

#include <cmath>

namespace pcb::mechanical {
using V = zones::Vertex;
inline bool hole_name(const string &name) {
	return name == "PCBStudio_NPTH" || name == "PCBStudio:NPTH";
}
inline Nm number(const Json &v) {
	return nm(v.get<string>() + "nm");
}
inline V point(const Json &p) {
	return { number(p.at(0)), number(p.at(1)) };
}
inline Json pair(V p) {
	return Json::array({ std::to_string(p.first), std::to_string(p.second) });
}
inline string coord(V p) {
	return mm(p.first) + " " + mm(p.second);
}
inline V offset(V a, V b, Nm distance) {
	return { a.first + ((b.first > a.first) - (b.first < a.first)) * distance,
		a.second + ((b.second > a.second) - (b.second < a.second)) * distance };
}
inline double length(V a, V b) {
	return std::hypot(a.first - b.first, a.second - b.second);
}
inline double distance(V p, V a, V b) {
	double x = b.first - a.first, y = b.second - a.second;
	double t = std::clamp(((p.first - a.first) * x + (p.second - a.second) * y) / (x * x + y * y), 0., 1.);
	return std::hypot((p.first - a.first) - t * x, (p.second - a.second) - t * y);
}

// The plan supplies one random UUID. Derive stable sibling IDs on replay.
inline string sibling(string id, size_t i) {
	require(valid_uuid(id), "Expected mechanical UUID", 2);
	const string hex = "0123456789abcdef";
	for (size_t k = id.size(); i; i >>= 4) {
		--k;
		id[k] = hex[hex.find(id[k]) ^ (i & 15)];
	}
	return id;
}

struct Corner {
	V p, start, mid, end;
	Nm r;
};
inline std::vector<Corner> corners(const Json &item) {
	const auto &points = item.at("points");
	const auto &radii = item.at("radii");
	const size_t n = points.size();
	require(n >= 3 && n <= 256 && radii.size() == n, "Use 3..256 corners and one radius per corner");
	zones::validate(points);
	std::vector<Corner> out;
	for (size_t i = 0; i < n; ++i) {
		V p = point(points[i]), a = point(points[(i + n - 1) % n]), b = point(points[(i + 1) % n]);
		Nm r = number(radii[i]);
		require(r == 0 || (r >= 1000 && ((a.first == p.first && b.second == p.second) || (a.second == p.second && b.first == p.first))), "Round only axis-aligned right angles, minimum radius 0.001 mm");
		require(length(p, b) > r + number(radii[(i + 1) % n]), "Corner radii consume an entire edge");
		// A quarter arc passes through the point 1 - cos(45°) in from each side.
		auto d = std::llround(r * (1.0 - std::sqrt(0.5)));
		out.push_back({ p, offset(p, a, r), p, offset(p, b, r), r });
		auto &c = out.back();
		c.mid = offset(p, { c.start.first + c.end.first - p.first, c.start.second + c.end.second - p.second }, d);
	}
	for (auto &c : out) {
		if (!c.r) {
			continue;
		}
		for (size_t i = 0; i < n; ++i) {
			auto a = out[i].p, b = out[(i + 1) % n].p;
			if (a != c.p && b != c.p) {
				require(distance(c.p, a, b) > c.r, "Rounded corner too close to another edge");
			}
		}
	}
	return out;
}

inline bool inside(V p, const std::vector<Corner> &path) {
	bool odd = false;
	V a = path.back().p;
	for (auto &c : path) {
		V b = c.p;
		if ((a.second > p.second) != (b.second > p.second) &&
				p.first < a.first + double(p.second - a.second) * (b.first - a.first) / (b.second - a.second)) {
			odd = !odd;
		}
		a = b;
	}
	return odd;
}

struct Opening {
	V lo, hi;
	double r;
	double gap(V p) const {
		return std::hypot(std::max<Nm>({ 0, lo.first - p.first, p.first - hi.first }),
					   std::max<Nm>({ 0, lo.second - p.second, p.second - hi.second })) -
				r;
	}
};
inline void validate(const Json &items) {
	require(items.contains("outline"), "Create a closed outline first");
	const auto path = corners(items.at("outline"));
	std::vector<Opening> openings;
	for (auto &[id, item] : items.items()) {
		if (id == "outline") {
			continue;
		}
		require(openings.size() < 512, "At most 512 mechanical openings");
		V p = point(item.at("position"));
		Opening o{ p, p, 0 };
		if (item.at("kind") == "hole") {
			o.r = number(item.at("diameter")) / 2.;
		} else {
			auto [w, h] = point(item.at("size"));
			require(w > 0 && h > 0, "Cutout dimensions must be positive");
			o.hi = { p.first + w, p.second + h };
		}
		V a = path.back().p;
		for (auto &c : path) {
			V b = c.p;
			require(o.gap(b) > c.r, "Opening too close to a corner");
			for (V q : { p, o.hi, V{ p.first, o.hi.second }, V{ o.hi.first, p.second } }) {
				require(distance(q, a, b) > o.r, "Opening touches the board edge");
			}
			if (!o.r) {
				// A segment can cross a rectangle even if every corner is inside.
				for (V q : { V{ p.first, o.hi.second }, V{ o.hi.first, p.second } }) {
					for (V s : { p, o.hi }) {
						require(!(zones::turn(a, b, q) * zones::turn(a, b, s) < 0 && zones::turn(q, s, a) * zones::turn(q, s, b) < 0), "Cutout intersects the outline");
					}
				}
			}
			a = b;
		}
		require(inside(p, path), "Opening lies outside the board");
		for (auto &other : openings) {
			V q{ std::clamp(other.lo.first, o.lo.first, o.hi.first), std::clamp(other.lo.second, o.lo.second, o.hi.second) };
			require(other.gap(q) > o.r, "Mechanical openings overlap or touch");
		}
		openings.push_back(o);
	}
}

inline string edge_suffix(const string &id) {
	return " (stroke (width 0.05) (type default)) (layer \"Edge.Cuts\") (uuid \"" + id + "\"))\n";
}
inline string encode(const Json &item) {
	string id = item.at("id");
	if (id == "outline") {
		auto path = corners(item);
		const auto &ids = item.at("ids");
		string text;
		size_t k = 0;
		for (size_t i = 0; i < path.size(); ++i) {
			auto &a = path[i], &b = path[(i + 1) % path.size()];
			text += "  (gr_line (start " + coord(a.end) + ") (end " + coord(b.start) + ")" + edge_suffix(ids.at(k++));
			if (b.r) {
				text += "  (gr_arc (start " + coord(b.start) + ") (mid " + coord(b.mid) + ") (end " + coord(b.end) + ")" + edge_suffix(ids.at(k++));
			}
		}
		return text;
	}
	auto p = point(item.at("position"));
	if (item.at("kind") == "cutout") {
		auto [w, h] = point(item.at("size"));
		return "  (gr_rect (start " + coord(p) + ") (end " + coord({ p.first + w, p.second + h }) + ") (fill no)" + edge_suffix(id);
	}
	const auto d = Copper::decimal(item.at("diameter"));
	return "  (footprint \"PCBStudio_NPTH\" (layer \"F.Cu\") (uuid \"" + id + "\") (at " + coord(p) + ")\n"
																									  "    (attr board_only exclude_from_pos_files exclude_from_bom)\n"
																									  "    (pad \"\" np_thru_hole circle (at 0 0) (size " +
			d + " " + d + ") (drill " + d +
			") (layers \"*.Cu\" \"*.Mask\") (uuid \"" + sibling(id, 1) + "\")))\n";
}

struct Edge {
	V a, b, mid;
	bool arc;
	string id;
};

// Recover logical corners from a closed chain of lines and tangent quarter arcs.
// Other curves remain viewable and cannot be replaced by the outline editor.
inline Json read_chain(std::vector<Edge> edges) {
	require(edges.size() >= 3 && edges.size() <= 512, "Unsupported edge count");
	auto first = std::find_if(edges.begin(), edges.end(), [](auto &e) { return !e.arc; });
	require(first != edges.end(), "No straight edges");
	std::vector<Edge> chain{ *first };
	edges.erase(first);
	while (!edges.empty()) {
		V p = chain.back().b;
		auto it = std::find_if(edges.begin(), edges.end(), [&](auto &e) { return p == e.a || p == e.b; });
		require(it != edges.end(), "Disconnected outline");
		if (it->b == p) {
			std::swap(it->a, it->b);
		}
		chain.push_back(*it);
		edges.erase(it);
	}
	require(chain.front().a == chain.back().b, "Open outline");
	Json pts = Json::array(), radii = Json::array(), ids = Json::array();
	for (size_t i = 0; i < chain.size(); ++i) {
		auto &line = chain[i], &prev = chain[(i + chain.size() - 1) % chain.size()];
		ids.push_back(line.id);
		if (line.arc) {
			require(!prev.arc, "Adjacent arcs");
			continue;
		}
		V p = line.a;
		Nm r = 0;
		if (prev.arc) {
			r = std::abs(prev.a.first - prev.b.first);
			require(r && r == std::abs(prev.a.second - prev.b.second), "Expected quarter circle");
			if (line.a.first == line.b.first) {
				p.second = prev.a.second;
			} else {
				p.first = prev.a.first;
			}
		}
		pts.push_back(pair(p));
		radii.push_back(std::to_string(r));
	}
	Json item = { { "id", "outline" }, { "kind", "outline" }, { "points", pts }, { "radii", radii }, { "ids", ids } };
	auto path = corners(item);
	size_t k = 0;
	for (size_t i = 0; i < path.size(); ++i) {
		auto &a = path[i], &b = path[(i + 1) % path.size()];
		auto &line = chain.at(k++);
		require(line.a == a.end && line.b == b.start, "Unsupported edge connection");
		if (b.r) {
			require(chain.at(k++).mid == b.mid, "Unsupported corner arc");
		}
	}
	return item;
}

struct Store {
	std::map<string, std::vector<Expr>> originals;
	bool enabled = false;
	void init(const Expr &root, const Copper &copper, Json &data) {
		Json items = Json::object();
		std::vector<Expr> rects;
		std::vector<Edge> edges;
		bool safe = !root.find("group") && !data.at("preview3D").at("incomplete").get<bool>() &&
				(!root.find("zone") || data.at("zonesEnabled") == true);
		for (auto &e : root.children) {
			auto id = e.value("uuid");
			bool hole = e.at(0) == "footprint" && hole_name(e.at(1));
			if (!hole && e.value("layer") != "Edge.Cuts") {
				continue;
			}
			bool unique = valid_uuid(id) && copper.uuids.contains(id) && copper.uuids.at(id) == 1;
			if ((e.find("locked") && e.value("locked") != "no") || (!id.empty() && !unique) || e.find("group") || e.find("radius")) {
				safe = false;
			}
			if (hole) {
				auto pad = e.find("pad");
				if (!unique || !pad || pad->at(2) != "np_thru_hole" || pad->at(3) != "circle" ||
						!pad->find("drill") || pad->get("drill").find("offset") || point(xy(pad->get("at"))) != V{ 0, 0 } ||
						std::count_if(e.children.begin(), e.children.end(), [](auto &c) { return c.at(0) == "pad"; }) != 1) {
					safe = false;
					continue;
				}
				auto d = nm(pad->value("drill"));
				if (d <= 0 || point(xy(pad->get("size"))) != V{ d, d } || pad->find("locked")) {
					safe = false;
				}
				items[id] = { { "kind", "hole" }, { "id", id }, { "position", xy(e.get("at")) }, { "diameter", std::to_string(d) } };
				originals[id].push_back(e);
			} else if (e.at(0) == "gr_poly") {
				auto pts = zones::points(e);
				if (items.contains("outline") || pts.size() < 3 || pts.size() > 256) {
					safe = false;
					continue;
				}
				Json radii = Json::array();
				for (size_t i = 0; i < pts.size(); ++i) {
					radii.push_back("0");
				}
				items["outline"] = { { "id", "outline" }, { "kind", "outline" }, { "ids", Json::array({ id }) },
					{ "points", pts }, { "radii", radii } };
				originals["outline"].push_back(e);
			} else if (e.at(0) == "gr_rect") {
				rects.push_back(e);
			} else if (e.at(0) == "gr_line" || e.at(0) == "gr_arc") {
				bool arc = e.at(0) == "gr_arc";
				edges.push_back({ point(xy(e.get("start"))), point(xy(e.get("end"))), arc ? point(xy(e.get("mid"))) : V{}, arc, id });
				originals["outline"].push_back(e);
			} else {
				safe = false;
			}
		}
		try {
			if (!edges.empty()) {
				require(!items.contains("outline"), "Multiple contours");
				items["outline"] = read_chain(edges);
			}
			if (edges.empty() && !rects.empty()) {
				auto span = [](const Expr &e) { return length(point(xy(e.get("start"))), point(xy(e.get("end")))); };
				std::iter_swap(rects.begin(), std::max_element(rects.begin(), rects.end(), [&](auto &a, auto &b) { return span(a) < span(b); }));
			}
			for (auto &e : rects) {
				auto a = point(xy(e.get("start"))), b = point(xy(e.get("end")));
				if (a.first > b.first) {
					std::swap(a.first, b.first);
				}
				if (a.second > b.second) {
					std::swap(a.second, b.second);
				}
				string id = e.value("uuid");
				if (!items.contains("outline")) {
					Json pts = Json::array({ pair(a), pair({ b.first, a.second }), pair(b), pair({ a.first, b.second }) });
					items["outline"] = { { "id", "outline" }, { "kind", "outline" }, { "ids", Json::array({ id }) },
						{ "points", pts }, { "radii", Json::array({ "0", "0", "0", "0" }) } };
					originals["outline"].push_back(e);
				} else {
					require(valid_uuid(id), "Cutout missing UUID");
					items[id] = { { "id", id }, { "kind", "cutout" }, { "position", pair(a) }, { "size", pair({ b.first - a.first, b.second - a.second }) } };
					originals[id].push_back(e);
				}
			}
			if (!items.empty()) {
				validate(items);
			}
			enabled = safe;
		} catch (const Error &) {
			enabled = false;
		}
		data["mechanicalEnabled"] = enabled;
		data["mechanical"] = std::move(items);
	}

	static bool accepts(const string &kind) {
		return kind == "setOutline" || kind == "addHole" || kind == "updateHole" || kind == "deleteHole" ||
				kind == "addCutout" || kind == "updateCutout" || kind == "deleteCutout";
	}
	Json edit(const Json &op, Json &items) const {
		require(enabled, "Use an unlocked single contour with straight edges or supported quarter arcs");
		string kind = op.at("op"), seed = op.at("id");
		require(valid_uuid(seed), "Expected lowercase UUID", 2);
		string id = kind == "setOutline" ? "outline" : seed;
		Json before = items.contains(id) ? items.at(id) : Json(nullptr);
		Json after = before;
		if (kind == "setOutline") {
			require(op.at("points").is_array() && op.at("points").size() <= 256, "Expected outline points", 2);
			require(op.size() == 3u + op.contains("radii") + op.contains("radius") && !(op.contains("radius") && op.contains("radii")), "Use radius or radii", 2);
			Json pts = Json::array(), radii = Json::array(), ids = Json::array();
			if (op.contains("radii")) {
				require(op.at("radii").is_array() && op.at("radii").size() == op.at("points").size(), "Missing corner radii", 2);
			}
			for (auto &p : op.at("points")) {
				auto r = Copper::length(op.contains("radii") ? op.at("radii").at(pts.size()) : op.value("radius", Json("0mm")));
				radii.push_back(r);
				pts.push_back(Copper::point(p));
			}
			after = { { "kind", "outline" }, { "id", id }, { "points", pts }, { "radii", radii } };
			auto path = corners(after);
			require(before.is_null() || before.at("points") != pts || before.at("radii") != radii, "Outline unchanged");
			size_t n = path.size() + std::count_if(path.begin(), path.end(), [](auto &c) { return c.r != 0; });
			for (size_t i = 0; i < n; ++i) {
				bool reuse = !before.is_null() && i < before.at("ids").size() && valid_uuid(before.at("ids")[i]);
				ids.push_back(reuse ? before.at("ids")[i].get<string>() : sibling(seed, i));
			}
			after["ids"] = ids;
		} else {
			string type = kind.ends_with("Hole") ? "hole" : "cutout";
			if (kind.starts_with("add")) {
				require(before.is_null() && !originals.contains(id), "Mechanical UUID already used");
				after = { { "id", id }, { "kind", type } };
			} else {
				require(!before.is_null() && before.at("kind") == type, "Unknown mechanical opening");
			}
			if (kind.starts_with("delete")) {
				require(op.size() == 2, "Delete expects just an ID", 2);
				after = nullptr;
			} else {
				for (auto &[key, value] : op.items()) {
					if (key == "id" || key == "op") {
						continue;
					}
					if (key == "position" || (type == "cutout" && key == "size")) {
						after[key] = Copper::point(value);
					} else if (type == "hole" && key == "diameter") {
						after[key] = Copper::length(value, true);
					} else {
						throw Error(2, "Unexpected mechanical field: " + key);
					}
				}
				require(after.contains("position") && after.contains(type == "hole" ? "diameter" : "size"), "Missing opening dimensions", 2);
				require(after != before, "Opening unchanged");
			}
		}
		if (after.is_null()) {
			items.erase(id);
		} else {
			items[id] = after;
		}
		return { { "op", kind }, { "id", id }, { "ref", id == "outline" ? "Edge.Cuts" : kind.ends_with("Hole") ? "NPTH"
																											   : "Cutout" },
			{ "beforeMechanical", before }, { "afterMechanical", after } };
	}

	void render(Patches &patches, const Json &initial, const Json &items, size_t insertion) const {
		for (auto &[id, item] : initial.items()) {
			if (items.contains(id) && items.at(id) == item) {
				continue;
			}
			auto &source = originals.at(id);
			if (items.contains(id) && item.at("kind") == "hole") {
				// Preserve reference properties and other KiCad metadata.
				const auto &fp = source.front(), &pad = fp.get("pad");
				patches.set(fp.atoms.at(1), "\"PCBStudio_NPTH\"");
				auto &hole = items.at(id);
				for (int i = 0; i < 2; ++i) {
					patches.set(fp.get("at").atoms.at(i + 1), Copper::decimal(hole.at("position")[i]));
					patches.set(pad.get("size").atoms.at(i + 1), Copper::decimal(hole.at("diameter")));
				}
				patches.set(pad.get("drill").atoms.at(1), Copper::decimal(hole.at("diameter")));
			} else {
				for (auto &e : source) {
					patches.erase(e);
				}
			}
		}
		for (auto &[id, item] : items.items()) {
			if (initial.contains(id) && (initial.at(id) == item || item.at("kind") == "hole")) {
				continue;
			}
			patches.edits[insertion].second += "\n" + encode(item);
		}
	}
};
} // namespace pcb::mechanical
