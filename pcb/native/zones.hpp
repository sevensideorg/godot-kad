#pragma once
#include "copper.hpp"

namespace pcb::zones {
using Vertex = std::pair<Nm, Nm>;

// The full range of two KiCad coordinates can exceed int32. Compare signed
// products without subtracting them, including on Windows without __int128.
inline int turn(Vertex a, Vertex b, Vertex c) {
	auto product = [](Nm x, Nm y) {
		return std::pair{ (x < 0) != (y < 0) && x && y, uint64_t(std::abs(x)) * uint64_t(std::abs(y)) };
	};
	auto p = product(b.first - a.first, c.second - a.second);
	auto q = product(b.second - a.second, c.first - a.first);
	if (p.first != q.first) {
		return p.first ? -1 : 1;
	}
	return ((p.second > q.second) - (p.second < q.second)) * (p.first ? -1 : 1);
}

inline void validate(const Json &points) {
	const size_t n = points.size();
	require(n >= 3 && n <= 1024, "Use 3..1024 zone corners");
	std::vector<Vertex> v;
	for (auto &p : points) {
		v.emplace_back(std::stoll(p.at(0).get<string>()), std::stoll(p.at(1).get<string>()));
	}
	auto disjoint = [](Nm a, Nm b, Nm c, Nm d) {
		return std::max(a, b) < std::min(c, d) || std::max(c, d) < std::min(a, b);
	};
	for (size_t i = 0; i < n; ++i) {
		auto a = v[i], b = v[(i + 1) % n], next = v[(i + 2) % n];
		require(a != b, "Duplicate zone corner");
		if (!turn(a, b, next)) {
			require(std::clamp(b, std::min(a, next), std::max(a, next)) == b, "Overlapping zone edges");
		}
		for (size_t j = i + 2; j < n; ++j) {
			if (i == 0 && j + 1 == n) {
				continue;
			}
			auto c = v[j], d = v[(j + 1) % n];
			if (!disjoint(a.first, b.first, c.first, d.first) && !disjoint(a.second, b.second, c.second, d.second) &&
					turn(a, b, c) * turn(a, b, d) <= 0 && turn(c, d, a) * turn(c, d, b) <= 0) {
				throw Error(5, "Zone boundary crosses or touches itself");
			}
		}
	}
}

inline string quote(const string &s) {
	string result = "\"";
	for (char c : s) {
		if (c == '\\' || c == '"') {
			result += '\\';
		}
		result += c;
	}
	return result + "\"";
}

inline Json points(const Expr &poly) {
	Json out = Json::array();
	if (auto pts = poly.find("pts")) {
		for (auto &p : pts->children) {
			if (p.at(0) != "xy") {
				return Json::array();
			}
			out.push_back(xy(p));
		}
	}
	return out;
}

inline Json fills(const Expr &zone, const string &layer) {
	Json out = Json::array();
	for (auto &e : zone.children) {
		if (e.at(0) == "filled_polygon" && e.value("layer") == layer) {
			auto pts = points(e);
			require(pts.size() >= 3, "Invalid KiCad fill polygon");
			out.push_back({ { "island", e.find("island") != nullptr }, { "points", std::move(pts) } });
		}
	}
	return out;
}

inline void invalidate(Json &item) {
	item["filled"] = false;
	item["fills"] = Json::array();
}

inline bool pending(const Json &items) {
	return std::any_of(items.begin(), items.end(), [](auto &z) { return z.at("editable") == true && z.at("filled") == false; });
}

inline Json change(const Json &before, const Json &after, string op) {
	const auto &item = after.is_null() ? before : after;
	return { { "op", op }, { "id", item.at("id") }, { "ref", "Zone " + item.at("layer").get<string>() },
		{ "beforeZone", before }, { "afterZone", after } };
}

inline string polygon(const Json &pts) {
	string out = "(pts";
	for (auto &p : pts) {
		out += " (xy " + Copper::pair(p) + ")";
	}
	return out + ")";
}

struct Store {
	std::map<string, Expr> originals;
	std::map<string, string> nets;
	bool enabled = false;

	void init(const Expr &root, const Copper &copper, Json &data) {
		enabled = copper.enabled;
		Json items = Json::object();
		for (auto &e : root.children) {
			if (e.at(0) == "net" && copper.nets.contains(e.at(1))) {
				nets[e.at(1)] = e.at(2);
			}
		}
		for (auto &e : root.children) {
			if (e.at(0) != "zone") {
				continue;
			}
			string id = e.value("uuid"), layer = e.value("layer"), net = e.value("net");
			auto pads = e.find("connect_pads"), fill = e.find("fill"), poly = e.find("polygon");
			auto pts = poly ? points(*poly) : Json::array();
			string connection = pads && pads->atoms.size() > 1 ? pads->at(1) : "thermal";
			bool locked = e.find("locked") && e.value("locked") != "no";
			const auto priority = std::stoll(e.value("priority", "0"));
			bool simple = priority >= 0 && priority <= 1000 && valid_uuid(id) && copper.uuids.contains(id) && copper.uuids.at(id) == 1 && !locked && !e.find("keepout") && !e.find("layers") &&
					!e.find("teardrop") && !e.find("rule_area") && (layer == "F.Cu" || layer == "B.Cu") &&
					nets.contains(net) && nets.at(net) == e.value("net_name") && pts.size() >= 3 && pts.size() <= 1024 &&
					pads && pads->find("clearance") && fill && fill->value("mode", "polygon") == "polygon" &&
					e.find("min_thickness") && e.value("filled_areas_thickness", "no") == "no" &&
					(connection == "yes" || connection == "thermal" || connection == "no") &&
					std::count_if(e.children.begin(), e.children.end(), [](auto &c) { return c.at(0) == "polygon"; }) == 1;
			if (simple) {
				try {
					validate(pts);
				} catch (const Error &) {
					simple = false;
				}
			}
			enabled &= simple;
			if (id.empty() || items.contains(id)) {
				id = "unsupported-" + std::to_string(e.start);
			}
			Json item = { { "id", id }, { "layer", layer }, { "net", net }, { "points", pts }, { "locked", locked },
				{ "clearance", std::to_string(nm(pads ? pads->value("clearance", "0") : "0")) },
				{ "minThickness", std::to_string(nm(e.value("min_thickness", "0"))) },
				{ "priority", priority },
				{ "connection", connection == "yes" ? "solid" : connection == "no" ? "none" : "thermal" },
				{ "filled", e.value("fill") == "yes" }, { "fills", Json::array() } };
			if (simple && item.at("filled") == true) {
				item["fills"] = fills(e, layer);
			}
			items[id] = std::move(item);
			originals.emplace(id, e);
		}
		for (auto &item : items) {
			item["editable"] = enabled;
		}
		data["zoneItems"] = std::move(items);
		data["zonesEnabled"] = enabled;
	}

	static bool accepts(const string &op) { return op == "addZone" || op == "updateZone" || op == "deleteZone"; }

	Json edit(const Json &op, const Json &items, const Copper &copper, const Json &delta) const {
		require(enabled, "Zones require a supported two-layer board with unlocked, single-outline copper zones");
		string kind = op.at("op"), id = op.at("id");
		require(valid_uuid(id), "Expected lowercase zone UUID", 2);
		Json before = items.contains(id) ? items.at(id) : Json(nullptr);
		Json after = before;
		if (kind == "deleteZone") {
			require(!before.is_null() && op.size() == 2, "Select a zone to delete");
			return change(before, nullptr, kind);
		}
		if (kind == "addZone") {
			require(before.is_null() && !copper.uuids.contains(id) && !delta.contains(id), "UUID already used");
			after = { { "id", id }, { "editable", true }, { "locked", false }, { "connection", "solid" },
				{ "clearance", "200000" }, { "minThickness", "200000" }, { "priority", 0 } };
			invalidate(after);
		} else {
			require(!before.is_null(), "Unknown zone UUID");
		}
		for (auto &[key, val] : op.items()) {
			if (key == "id" || key == "op") {
				continue;
			} else if (key == "layer" || key == "net" || key == "connection") {
				after[key] = val.get<string>();
			} else if (key == "priority") {
				require(val.is_number_integer() && val >= 0 && val <= 1000, "Priority must be 0..1000", 2);
				after[key] = val;
			} else if (key == "clearance" || key == "minThickness") {
				after[key] = Copper::length(val, true);
			} else if (key == "points") {
				require(val.is_array() && val.size() <= 1024, "Expected a polygon", 2);
				Json pts = Json::array();
				for (auto &p : val) {
					pts.push_back(Copper::point(p));
				}
				validate(pts);
				after[key] = std::move(pts);
			} else {
				throw Error(2, "Unexpected zone field: " + key);
			}
		}
		require(after.contains("net") && after.contains("layer") && after.contains("points"), "Zone requires net, layer and points", 2);
		require(nets.contains(after.at("net").get<string>()), "Choose a named board net");
		require(after.at("layer") == "F.Cu" || after.at("layer") == "B.Cu", "Choose F.Cu or B.Cu");
		require(after.at("connection") == "solid" || after.at("connection") == "thermal" || after.at("connection") == "none", "Unknown pad connection");
		require(after != before, "No zone changes");
		invalidate(after);
		return change(before, after, kind);
	}

	// Edit individual fields of imported zones. Only synthesized polygons
	// with validated numeric coordinates can enter the saved board.
	string encode(const Json &z, const string &source) const {
		string id = z.at("id"), net = z.at("net"), layer = quote(z.at("layer"));
		string pads = "(connect_pads" + string(z.at("connection") == "solid" ? " yes" : z.at("connection") == "none" ? " no" : "") +
				" (clearance " + Copper::decimal(z.at("clearance")) + "))";
		string fill = z.at("filled") == true ? " yes" : "";
		string tail;
		for (auto &f : z.at("fills")) {
			tail += "\n    (filled_polygon (layer " + layer + ")" + (f.at("island") == true ? " (island)" : "") + " " + polygon(f.at("points")) + ")";
		}
		std::map<string, string> fields = { { "net", net }, { "net_name", quote(nets.at(net)) }, { "layer", layer },
			{ "priority", z.at("priority").dump() }, { "min_thickness", Copper::decimal(z.at("minThickness")) } };
		if (!originals.contains(id)) {
			string s = "  (zone (uuid " + quote(id) + ") (hatch edge 0.5)";
			for (auto &[k, v] : fields) {
				s += " (" + k + " " + v + ")";
			}
			return s + " " + pads + " (filled_areas_thickness no) (fill" + fill + " (thermal_gap 0.3) (thermal_bridge_width 0.35)) (polygon " + polygon(z.at("points")) + ")" + tail + ")";
		}
		auto &e = originals.at(id);
		Patches patch;
		for (auto &[key, value] : fields) {
			if (auto child = e.find(key)) {
				patch.set(child->atoms.at(1), value);
			} else {
				tail += " (" + key + " " + value + ")";
			}
		}
		auto &p = e.get("connect_pads");
		patch.edits[p.start] = { p.end - p.start, pads };
		auto &boundary = e.get("polygon");
		patch.edits[boundary.start] = { boundary.end - boundary.start, "(polygon " + polygon(z.at("points")) + ")" };
		auto &setting = e.get("fill");
		patch.edits[setting.start] = { setting.atoms.back().end - setting.start, "(fill" + fill };
		for (auto &child : e.children) {
			if (child.at(0) == "filled_polygon") {
				patch.erase(child);
			}
		}
		patch.insert(e.end - 1, tail);
		string text = source.substr(e.start, e.end - e.start);
		for (auto &[pos, edit] : patch.edits) {
			text.replace(pos - e.start, edit.first, edit.second);
		}
		return text;
	}

	void render(Patches &patches, const string &source, const Json &initial, const Json &items, size_t insertion) const {
		for (auto &[id, e] : originals) {
			if (!items.contains(id)) {
				patches.erase(e);
			} else if (initial.at(id) != items.at(id)) {
				patches.edits[e.start] = { e.end - e.start, encode(items.at(id), source) };
			} else if (enabled && nets.contains(e.value("net")) && nets.at(e.value("net")) != e.value("net_name")) {
				patches.set(e.get("net_name").atoms.at(1), quote(nets.at(e.value("net"))));
			}
		}
		for (auto &[id, z] : items.items()) {
			if (!originals.contains(id)) {
				patches.edits[insertion].second += "\n" + encode(z, source) + "\n";
			}
		}
	}
};
} // namespace pcb::zones
