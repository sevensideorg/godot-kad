#pragma once
#include "zones.hpp"

namespace pcb::schematic {
inline string property(const Expr &e, const string &key, string fallback = "") {
	for (auto &p : e.children) {
		if (p.at(0) == "property" && p.at(1) == key) {
			return p.at(2);
		}
	}
	return fallback;
}
inline std::pair<int, int> unit(const string &name) {
	auto b = name.find_last_of('_');
	require(b != string::npos, "Missing symbol body style");
	auto a = name.find_last_of('_', b - 1);
	require(a != string::npos, "Missing symbol unit");
	auto number = [](const string &s) {require(!s.empty()&&s.size()<4&&s.find_first_not_of("0123456789")==string::npos,"Invalid symbol unit");return std::stoi(s); };
	return { number(name.substr(a + 1, b - a - 1)), number(name.substr(b + 1)) };
}
inline Json model(const Expr &e, const string &source) {
	require(!e.find("extends"), "Inherited symbols need a resolved embedded definition");
	Json pins = Json::object();
	int units = 1;
	for (auto &body : e.children) {
		if (body.at(0) == "symbol") {
			auto [u, style] = unit(body.at(1));
			units = std::max(units, u);
			if (style > 1) {
				continue;
			}
			for (auto &p : body.children) {
				if (p.at(0) == "pin") {
					string n = p.value("number"), label = p.value("name");
					require(!n.empty() && !pins.contains(n), "Ambiguous duplicate symbol pin " + n);
					auto &at = p.get("at");
					pins[n] = { { "label", label == "~" ? "" : label }, { "type", p.at(1) }, { "unit", u }, { "position", xy(at) }, { "angle", degrees(at_angle(at)) }, { "length", std::to_string(nm(p.value("length"))) } };
				}
			}
		}
	}
	require(!pins.empty() && units <= 64, "Expected numbered pins in 1..64 symbol units");
	return { { "prefix", property(e, "Reference", "U") }, { "pins", pins }, { "source", source.substr(e.start, e.end - e.start) } };
}
inline int units(const Json &model) {
	int n = 1;
	for (auto &p : model.at("pins")) {
		n = std::max(n, p.value("unit", 1));
	}
	return n;
}
// Drawing coordinates use +Y down. Original library expressions are retained for export.
inline Json drawing(const Expr &e) {
	Json out = { { "kind", e.at(0) }, { "points", Json::array() } };
	auto &pts = out["points"];
	auto push = [&](double x, double y) { pts.push_back({ std::to_string(std::llround(x)), std::to_string(std::llround(-y)) }); };
	auto point = [&](const Expr &p) { push(nm(p.at(1)), nm(p.at(2))); };
	string k = e.at(0);
	if (k == "polyline") {
		for (auto &p : e.get("pts").children) {
			point(p);
		}
	} else if (k == "bezier") {
		auto &p = e.get("pts").children;
		require(p.size() == 4, "Expected cubic symbol bezier");
		for (int i = 0; i <= 32; ++i) {
			double t = i / 32., q = 1 - t, x = 0, y = 0;
			for (int j = 0; j < 4; ++j) {
				double w = j == 0 ? q * q * q : j == 1 ? 3 * q * q * t
						: j == 2					   ? 3 * q * t * t
													   : t * t * t;
				x += w * nm(p[j].at(1));
				y += w * nm(p[j].at(2));
			}
			push(x, y);
		}
	} else if (k == "rectangle") {
		auto a = xy(e.get("start")), b = xy(e.get("end"));
		for (auto p : Json::array({ a, Json::array({ b[0], a[1] }), b, Json::array({ a[0], b[1] }), a })) {
			push(nm(p[0].get<string>() + "nm"), nm(p[1].get<string>() + "nm"));
		}
	} else if (k == "circle") {
		auto &c = e.get("center");
		double x = nm(c.at(1)), y = nm(c.at(2)), r = nm(e.value("radius"));
		for (int i = 0; i <= 64; ++i) {
			double t = i * 2 * std::numbers::pi / 64;
			push(x + r * std::cos(t), y + r * std::sin(t));
		}
	} else if (k == "arc") {
		auto a = xy(e.get("start")), b = xy(e.get("mid")), c = xy(e.get("end"));
		double ax = nm(a[0].get<string>() + "nm"), ay = nm(a[1].get<string>() + "nm"), bx = nm(b[0].get<string>() + "nm"), by = nm(b[1].get<string>() + "nm"), cx = nm(c[0].get<string>() + "nm"), cy = nm(c[1].get<string>() + "nm");
		double d = 2 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by));
		require(std::abs(d) > 1, "Degenerate symbol arc");
		double aa = ax * ax + ay * ay, bb = bx * bx + by * by, cc = cx * cx + cy * cy, x = (aa * (by - cy) + bb * (cy - ay) + cc * (ay - by)) / d, y = (aa * (cx - bx) + bb * (ax - cx) + cc * (bx - ax)) / d;
		double start = std::atan2(ay - y, ax - x), mid = std::atan2(by - y, bx - x), end = std::atan2(cy - y, cx - x), tau = 2 * std::numbers::pi;
		auto positive = [&](double v) { return std::fmod(v + 2 * tau, tau); };
		double sweep = positive(end - start);
		if (positive(mid - start) > sweep) {
			sweep -= tau;
		}
		double r = std::hypot(ax - x, ay - y);
		for (int i = 0; i <= 64; ++i) {
			double t = start + sweep * i / 64;
			push(x + r * std::cos(t), y + r * std::sin(t));
		}
	} else if (k == "text") {
		out["text"] = e.at(1);
		auto p = xy(e.get("at"));
		out["position"] = { p[0], std::to_string(-nm(p[1].get<string>() + "nm")) };
	} else {
		out["unsupported"] = true;
	}
	if (auto f = e.find("fill")) {
		out["fill"] = f->value("type");
	}
	return out;
}
inline Json geometry(const Json &model, int selected) {
	Json out = { { "pins", Json::array() }, { "drawings", Json::array() }, { "complete", true } };
	for (auto &[n, p] : model.at("pins").items()) {
		if (p.value("unit", 1) == 0 || p.value("unit", 1) == selected) {
			auto pin = p;
			pin["number"] = n;
			if (p.contains("position")) {
				pin["offset"] = { p.at("position")[0], std::to_string(-nm(p.at("position")[1].get<string>() + "nm")) };
			}
			out["pins"].push_back(pin);
		}
	}
	if (model.contains("source")) {
		string src = model.at("source");
		auto e = Parser(src).parse("symbol");
		for (auto &body : e.children) {
			if (body.at(0) == "symbol") {
				auto [u, style] = unit(body.at(1));
				if ((u != 0 && u != selected) || style > 1) {
					continue;
				}
				for (auto &g : body.children) {
					if (g.at(0) != "pin") {
						auto path = drawing(g);
						if (path.value("unsupported", false)) {
							out["complete"] = false;
						}
						out["drawings"].push_back(path);
					}
				}
			}
		}
	}
	return out;
}
inline Json read(const string &source) {
	auto root = Parser(source).parse("kicad_sch");
	Json out = { { "uuid", root.value("uuid") }, { "generator", root.value("generator") }, { "symbols", Json::array() }, { "children", Json::array() }, { "artwork", Json::array() }, { "preserve", root.value("generator") != "pcb_studio" } };
	require(valid_uuid(root.value("uuid")), "Missing schematic document UUID");
	Json models = Json::object();
	for (auto &e : root.get("lib_symbols").children) {
		if (e.at(0) == "symbol") {
			try {
				models[e.at(1)] = model(e, source);
			} catch (const Error &) {
				models[e.at(1)] = nullptr;
			}
		}
	}
	std::set<string> ids;
	for (auto &e : root.children) {
		string k = e.at(0), id = e.value("uuid");
		if (!id.empty()) {
			require(ids.insert(id).second, "Duplicate schematic item UUID");
		}
		if (k == "sheet") {
			out["children"].push_back({ { "id", id }, { "file", property(e, "Sheetfile") }, { "name", property(e, "Sheetname") } });
			auto a = xy(e.get("at")), size = xy(e.get("size"));
			Nm x = nm(a[0].get<string>() + "nm"), y = nm(a[1].get<string>() + "nm"), w = nm(size[0].get<string>() + "nm"), h = nm(size[1].get<string>() + "nm");
			Json pts = Json::array();
			for (auto p : std::vector<std::pair<Nm, Nm>>{ { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h }, { x, y } }) {
				pts.push_back({ std::to_string(p.first), std::to_string(p.second) });
			}
			out["artwork"].push_back({ { "id", id }, { "kind", "sheet" }, { "points", pts }, { "text", property(e, "Sheetname") }, { "position", a } });
			for (auto &pin : e.children) {
				if (pin.at(0) == "pin") {
					out["artwork"].push_back({ { "kind", "sheet_pin" }, { "text", pin.at(1) }, { "position", xy(pin.get("at")) } });
				}
			}
		} else if (k == "symbol") {
			string lib = e.value("lib_id");
			require(models.contains(lib) && !models.at(lib).is_null(), "Unsupported or missing symbol definition: " + lib);
			require(e.value("convert", "1") == "1", "Alternate symbol body styles are preserved but not editable");
			int u = std::stoi(e.value("unit", "1"));
			auto m = models.at(lib);
			require(u > 0 && u <= units(m), "Unknown symbol unit");
			Json paths = Json::object();
			if (auto instances = e.find("instances")) {
				for (auto &project : instances->children) {
					for (auto &p : project.children) {
						if (p.at(0) == "path") {
							paths[p.at(1)] = p.value("reference");
						}
					}
				}
			}
			out["symbols"].push_back({ { "id", id }, { "libId", lib }, { "modelRef", lib }, { "unit", u }, { "position", xy(e.get("at")) }, { "angle", degrees(at_angle(e.get("at"))) }, { "mirror", e.value("mirror") }, { "ref", property(e, "Reference") }, { "value", property(e, "Value") }, { "package", property(e, "Footprint") }, { "paths", paths }, { "onBoard", e.value("on_board", "yes") != "no" } });
			if (u != 1 || units(m) > 1 || !lib.starts_with("PCBStudio:") || at_angle(e.get("at")) || e.find("mirror")) {
				out["preserve"] = true;
			}
		} else if (k == "wire" || k == "bus" || k == "junction" || k == "label" || k == "global_label" || k == "hierarchical_label" || k == "text" || k == "no_connect") {
			Json item = { { "id", id }, { "kind", k } };
			if (auto pts = e.find("pts")) {
				item["points"] = Json::array();
				for (auto &p : pts->children) {
					item["points"].push_back(xy(p));
				}
			}
			if (auto at = e.find("at")) {
				item["position"] = xy(*at);
			}
			if (e.atoms.size() > 1) {
				item["text"] = e.at(1);
			}
			out["artwork"].push_back(item);
			if (k != "global_label") {
				out["preserve"] = true;
			}
		}
	}
	out["models"] = models;
	return out;
}
inline void validate(const Json &project) {
	require(project.is_object() && project.size() == 4 && project.contains("root") && project.at("documents").is_object() && project.at("pages").is_object() && project.at("instances").is_object(), "Invalid schematic project");
	require(project.at("documents").size() <= 256 && project.at("pages").size() <= 256 && project.at("instances").size() <= 4096, "Schematic project limit exceeded");
	require(project.at("documents").contains(project.at("root").get<string>()), "Missing root schematic");
	std::map<string, std::set<string>> symbols;
	for (auto &[id, doc] : project.at("documents").items()) {
		auto parsed = read(doc.at("source"));
		require(parsed.at("uuid") == id, "Schematic document identity changed");
		for (auto &s : parsed.at("symbols")) {
			symbols[id].insert(s.at("id"));
		}
	}
	for (auto &[id, p] : project.at("pages").items()) {
		require((id.empty() || valid_uuid(id)) && project.at("documents").contains(p.at("document").get<string>()), "Unknown schematic page");
		if (!id.empty()) {
			require(project.at("pages").contains(p.at("parent").get<string>()) && p.at("parent") != id, "Missing schematic parent");
		}
		string parent = id;
		for (int depth = 0; !parent.empty(); ++depth) {
			require(depth < 16, "Schematic page cycle");
			parent = project.at("pages").at(parent).at("parent");
		}
	}
	for (auto &[id, s] : project.at("instances").items()) {
		require(valid_uuid(id) && project.at("pages").contains(s.at("sheet").get<string>()) && symbols[s.at("document").get<string>()].contains(s.at("symbol").get<string>()) && (s.at("footprint") == "" || valid_uuid(s.at("footprint"))), "Invalid schematic instance");
	}
}
inline const Json &project(const Json &design) {
	static const Json empty = nullptr;
	return design.contains("schematic") && design.at("schematic").contains("project") ? design.at("schematic").at("project") : empty;
}
inline Json transform_point(Json p, const Json &symbol, bool local = true) {
	double x = nm(p[0].get<string>() + "nm"), y = nm(p[1].get<string>() + "nm");
	string mirror = symbol.value("mirror", "");
	if (local) {
		if (mirror == "x") {
			y = -y;
		}
		if (mirror == "y") {
			x = -x;
		}
		double a = angle(symbol.value("angle", "0")) * std::numbers::pi / 180000000.;
		double c = std::cos(a), s = std::sin(a), u = x;
		x = c * x + s * y;
		y = -s * u + c * y;
	}
	return { std::to_string(std::llround(x)), std::to_string(std::llround(y)) };
}
inline Json encode(const Json &project, const Json &symbols) {
	validate(project);
	Json result = Json::object();
	for (auto &[docid, document] : project.at("documents").items()) {
		string source = document.at("source");
		auto root = Parser(source).parse("kicad_sch");
		Patches patch;
		std::map<string, Json> desired;
		std::map<string, std::map<string, string>> references;
		std::map<std::pair<string, string>, Json> endpoints;
		for (auto &s : symbols) {
			if (s.value("document", "") == docid) {
				string id = s.at("sourceId");
				if (desired.contains(id)) {
					require(desired.at(id).at("position") == s.at("position") && desired.at(id).at("value") == s.at("value") && desired.at(id).at("package") == s.at("package"), "Edit conflicting reused sheet instances in KiCad");
				}
				desired[id] = s;
				auto &binding = project.at("instances").at(s.at("id").get<string>());
				references[id][project.at("pages").at(binding.at("sheet").get<string>()).at("path")] = s.at("ref");
			}
		}
		auto setpoint = [&](const Expr &at, const Json &p) {patch.set(at.atoms.at(1),mm(nm(p[0].get<string>()+"nm")));patch.set(at.atoms.at(2),mm(nm(p[1].get<string>()+"nm"))); };
		for (auto &e : root.children) {
			if (e.at(0) == "sheet") {
				string child;
				for (auto &[id, p] : project.at("pages").items()) {
					if (p.at("document") == docid) {
						for (auto &[cid, c] : project.at("pages").items()) {
							if (c.at("parent") == id && c.at("path").get<string>().ends_with("/" + e.value("uuid"))) {
								child = c.at("document");
							}
						}
					}
				}
				require(!child.empty(), "Missing preserved child sheet");
				for (auto &p : e.children) {
					if (p.at(0) == "property" && p.at(1) == "Sheetfile") {
						patch.set(p.atoms.at(2), zones::quote("sheet-" + child + ".kicad_sch"));
					}
				}
			}
			if (e.at(0) != "symbol" || !desired.contains(e.value("uuid"))) {
				continue;
			}
			auto &s = desired.at(e.value("uuid"));
			auto old = xy(e.get("at"));
			auto pos = s.at("position");
			Nm dx = nm(pos[0].get<string>() + "nm") - nm(old[0].get<string>() + "nm"), dy = nm(pos[1].get<string>() + "nm") - nm(old[1].get<string>() + "nm");
			setpoint(e.get("at"), pos);
			for (auto &p : e.children) {
				if (p.at(0) == "property") {
					string field = p.at(1);
					if (field == "Reference" && std::any_of(references[e.value("uuid")].begin(), references[e.value("uuid")].end(), [&](auto &r) { return r.second != s.at("ref").get<string>(); })) {
						continue;
					}
					if (field == "Reference" || field == "Value" || field == "Footprint") {
						patch.set(p.atoms.at(2), zones::quote(s.at(field == "Reference" ? "ref" : field == "Value" ? "value"
																												   : "package")));
					}
					if (dx || dy) {
						auto point = xy(p.get("at"));
						point = { std::to_string(nm(point[0].get<string>() + "nm") + dx), std::to_string(nm(point[1].get<string>() + "nm") + dy) };
						setpoint(p.get("at"), point);
					}
				}
			}
			if (auto paths = e.find("instances")) {
				for (auto &p : paths->children) {
					for (auto &path : p.children) {
						if (auto r = path.find("reference")) {
							auto &refs = references[e.value("uuid")];
							if (refs.contains(path.at(1))) {
								patch.set(r->atoms.at(1), zones::quote(refs.at(path.at(1))));
							}
						}
					}
				}
			}
			if (dx || dy) {
				for (auto &pin : s.at("pins")) {
					auto off = pin.at("offset");
					string x = std::to_string(nm(old[0].get<string>() + "nm") + nm(off[0].get<string>() + "nm")), y = std::to_string(nm(old[1].get<string>() + "nm") + nm(off[1].get<string>() + "nm"));
					endpoints[{ x, y }] = { std::to_string(nm(x + "nm") + dx), std::to_string(nm(y + "nm") + dy) };
				}
			}
		}
		for (auto &e : root.children) {
			if (e.at(0) == "symbol" || e.at(0) == "sheet") {
				continue;
			}
			auto update = [&](const Expr &p) {auto v=xy(p);auto it=endpoints.find({v[0].get<string>(),v[1].get<string>()});if(it!=endpoints.end()){setpoint(p,it->second);
} };
			if (auto pts = e.find("pts")) {
				for (auto &p : pts->children) {
					if (p.at(0) == "xy") {
						update(p);
					}
				}
			}
			if (auto at = e.find("at")) {
				update(*at);
			}
		}
		result[docid == project.at("root").get<string>() ? "root" : "sheet-" + docid + ".kicad_sch"] = patch.apply(source);
	}
	return result;
}

} // namespace pcb::schematic
