#pragma once
#include "placement.hpp"

#include <cmath>
#include <numbers>
#include <set>

namespace pcb::geometry {
// Display geometry is derived from the original S-expressions. It never replaces
// the source or the exact coordinates patched by placement/undo.
constexpr double tolerance = 250.; // nm; plus integer coordinate rounding
struct Point {
	double x = 0, y = 0;
	Point operator+(Point b) const { return { x + b.x, y + b.y }; }
	Point operator-(Point b) const { return { x - b.x, y - b.y }; }
	Point operator*(double k) const { return { x * k, y * k }; }
	double length() const { return std::hypot(x, y); }
};
inline double cross(Point a, Point b) {
	return a.x * b.y - a.y * b.x;
}
inline Point point(const Expr &e) {
	return { double(nm(e.at(1))), double(nm(e.at(2))) };
}
inline Point rotate(Point p, double degrees) {
	auto a = degrees * std::numbers::pi / 180.;
	return { p.x * std::cos(a) + p.y * std::sin(a), p.y * std::cos(a) - p.x * std::sin(a) };
}
inline Json pair(Point p) {
	return Json::array({ std::to_string(std::llround(p.x)), std::to_string(std::llround(p.y)) });
}
inline Json path(const std::vector<Point> &points) {
	Json out = Json::array();
	for (auto p : points) {
		auto v = pair(p);
		if (out.empty() || out.back() != v) {
			out.push_back(v);
		}
	}
	if (out.size() > 1 && out.front() == out.back()) {
		out.erase(out.end() - 1);
	}
	return out;
}
inline int steps(double radius, double sweep) {
	if (radius <= 0) {
		return 1;
	}
	auto step = 2 * std::acos(std::clamp(1 - tolerance / radius, -1., 1.));
	int n = std::max(1, int(std::ceil(std::abs(sweep) / step)));
	require(n <= 8192, "Geometry exceeds display tessellation limit");
	return n;
}
inline std::vector<Point> rounded(Point size, double radius, Point center = {}) {
	require(size.x > 0 && size.y > 0, "Invalid geometry size");
	double r = std::clamp(radius, 0., std::min(size.x, size.y) / 2);
	std::vector<Point> out;
	int count = r > 0 ? std::max(1, steps(r, std::numbers::pi / 2)) : 0;
	for (int k = 0; k < 4; ++k) {
		Point c{ (size.x / 2 - r) * (k == 0 || k == 3 ? 1 : -1), (size.y / 2 - r) * (k < 2 ? 1 : -1) };
		for (int j = 0; j <= count; ++j) {
			double a = (k + (count ? double(j) / count : 0)) * std::numbers::pi / 2;
			out.push_back(center + c + Point{ r * std::cos(a), r * std::sin(a) });
		}
	}
	return out;
}
inline std::vector<Point> arc(Point a, Point mid, Point b) {
	Point u = mid - a, v = b - a;
	double d = 2 * cross(u, v);
	require(std::abs(d) > 1e-8, "Degenerate display arc");
	Point c = a + Point{ (v.y * (u.x * u.x + u.y * u.y) - u.y * (v.x * v.x + v.y * v.y)) / d, (u.x * (v.x * v.x + v.y * v.y) - v.x * (u.x * u.x + u.y * u.y)) / d };
	double r = (a - c).length(), start = std::atan2(a.y - c.y, a.x - c.x), delta = std::atan2(b.y - c.y, b.x - c.x) - start;
	if (cross(u, v) > 0 && delta <= 0) {
		delta += 2 * std::numbers::pi;
	}
	if (cross(u, v) < 0 && delta >= 0) {
		delta -= 2 * std::numbers::pi;
	}
	int n = steps(r, delta);
	std::vector<Point> out{ a };
	for (int i = 1; i < n; ++i) {
		double t = start + delta * i / n;
		out.push_back(c + Point{ r * std::cos(t), r * std::sin(t) });
	}
	out.push_back(b);
	return out;
}
inline void cubic(std::vector<Point> &out, Point a, Point b, Point c, Point d, int depth = 0) {
	Point chord = d - a;
	double length = chord.length();
	auto distance = [&](Point p) { return length > 0 ? std::abs(cross(chord, p - a)) / length : (p - a).length(); };
	// Also bound the control polygon's excess, including collinear reversals.
	if (std::max(distance(b), distance(c)) <= tolerance && (b - a).length() + (c - b).length() + (d - c).length() - length <= tolerance) {
		out.push_back(d);
		return;
	}
	require(depth < 20 && out.size() < 8192, "Curve exceeds display tessellation limit");
	Point ab = (a + b) * .5, bc = (b + c) * .5, cd = (c + d) * .5, x = (ab + bc) * .5, y = (bc + cd) * .5, m = (x + y) * .5;
	cubic(out, a, ab, x, m, depth + 1);
	cubic(out, m, y, cd, d, depth + 1);
}

inline Json element(std::vector<Point> points, bool closed, bool fill, double width) {
	return { { "points", path(points) }, { "closed", closed }, { "filled", fill }, { "width", std::to_string(std::llround(width)) } };
}
inline Json graphic(const Expr &e) {
	string kind = e.at(0);
	auto width = e.find("stroke") ? e.get("stroke").value("width", "0") : e.value("width", "0");
	double w = nm(width);
	require(w >= 0, "Negative graphic width");
	bool filled = e.value("fill") == "yes" || e.value("fill") == "solid";
	std::vector<Point> points;
	bool closed = false;
	if (kind == "fp_line" || kind == "gr_line") {
		points = { point(e.get("start")), point(e.get("end")) };
	} else if (kind == "fp_rect" || kind == "gr_rect") {
		auto a = point(e.get("start")), b = point(e.get("end"));
		points = { a, { b.x, a.y }, b, { a.x, b.y } };
		closed = true;
	} else if (kind == "fp_circle" || kind == "gr_circle") {
		auto c = point(e.get("center"));
		double r = (point(e.get("end")) - c).length();
		points = rounded({ 2 * r, 2 * r }, r, c);
		closed = true;
	} else if (kind == "fp_arc" || kind == "gr_arc") {
		points = arc(point(e.get("start")), point(e.get("mid")), point(e.get("end")));
	} else if (kind == "fp_poly" || kind == "gr_poly") {
		for (auto &p : e.get("pts").children) {
			if (p.at(0) == "xy") {
				points.push_back(point(p));
			} else if (p.at(0) == "arc") {
				auto curve = arc(point(p.get("start")), point(p.get("mid")), point(p.get("end")));
				points.insert(points.end(), curve.begin(), curve.end());
			} else {
				throw Error(5, "Unsupported polygon point: " + p.at(0));
			}
		}
		closed = true;
	} else if (kind == "fp_curve" || kind == "gr_curve") {
		auto &p = e.get("pts").children;
		require(p.size() == 4, "Expected cubic control points");
		points.push_back(point(p[0]));
		cubic(points, point(p[0]), point(p[1]), point(p[2]), point(p[3]));
	} else {
		throw Error(5, "Unsupported graphic: " + kind);
	}
	require(points.size() >= 2 && points.size() <= 16384, "Invalid display path");
	return element(points, closed, filled, w);
}
inline Json bounds(const Json &elements) {
	Point lo{ INFINITY, INFINITY }, hi{ -INFINITY, -INFINITY };
	for (auto &e : elements) {
		double r = nm(e.at("width").get<string>() + "nm") / 2.;
		for (auto &p : e.at("points")) {
			double x = nm(p[0].get<string>() + "nm"), y = nm(p[1].get<string>() + "nm");
			lo.x = std::min(lo.x, x - r);
			lo.y = std::min(lo.y, y - r);
			hi.x = std::max(hi.x, x + r);
			hi.y = std::max(hi.y, y + r);
		}
	}
	return std::isfinite(lo.x) ? Json::array({ pair(lo), pair(hi) }) : Json(nullptr);
}

// Canonical display paths for non-Godot consumers; reuse the core tessellator.
inline Json drawing_paths(const Json &data) {
	Json result = { { "version", 1 }, { "toleranceNm", "250" }, { "edges", Json::array() }, { "arcs", Json::array() } };
	auto pts = [](const Json &pairs) { std::vector<Point> out; for (auto &p : pairs) out.push_back({ std::stod(p[0].get<string>()), std::stod(p[1].get<string>()) }); return out; };
	for (auto &edge : data.at("preview3D").at("edges")) {
		auto p = pts(edge.at("points")); auto kind = edge.at("kind").get<string>();
		bool closed = kind == "gr_rect" || kind == "gr_circle" || kind == "gr_poly";
		if (kind == "gr_rect" && p.size() == 2) p = { p[0], { p[1].x, p[0].y }, p[1], { p[0].x, p[1].y } };
		else if (kind == "gr_circle" && p.size() == 2) { double r = (p[1]-p[0]).length(); p = rounded({r*2,r*2},r,p[0]); }
		else if (kind == "gr_arc" && p.size() == 3) p = arc(p[0],p[1],p[2]);
		result["edges"].push_back({ { "points", path(p) }, { "closed", closed } });
	}
	for (auto item : data.at("preview3D").at("arcs")) {
		auto p = pts(item.at("points"));
		if (p.size() == 3) item["points"] = path(arc(p[0],p[1],p[2]));
		result["arcs"].push_back(item);
	}
	return result;
}

inline void footprint_edges(Json &data) {
	for (auto &fp : data.at("footprints")) {
		for (auto &issue : fp.at("geometryIssues")) {
			if (issue.value("layer", "") == "Edge.Cuts") {
				data["preview3D"]["incomplete"] = true;
			}
		}
		if (!fp.contains("graphicsRef")) {
			continue;
		}
		for (auto &g : data.at("geometryProfiles").at(fp.at("graphicsRef").get<string>()).at("elements")) {
			if (g.at("layer") != "Edge.Cuts") {
				continue;
			}
			Json points = Json::array();
			for (auto &v : g.at("points")) {
				Point p{ double(nm(v[0].get<string>() + "nm")), double(nm(v[1].get<string>() + "nm")) };
				if (fp.at("geometryMirrored") == true) {
					p.y = -p.y;
				}
				p = rotate(p, double(angle(fp.at("angle"))) / 1e6) + Point{ double(nm(fp.at("position")[0].get<string>() + "nm")), double(nm(fp.at("position")[1].get<string>() + "nm")) };
				points.push_back(pair(p));
			}
			data["preview3D"]["edges"].push_back({ { "kind", g.at("closed") == true ? "gr_poly" : "gr_line" }, { "points", points } });
		}
	}
}

struct Profiles {
	Json values = Json::object();
	std::map<string, string> keys;
	std::map<string, string> pad_keys;
	string add(const Json &profile) {
		string key = profile.dump();
		auto it = keys.find(key);
		if (it != keys.end()) {
			return it->second;
		}
		string id = "g" + std::to_string(values.size());
		keys[key] = id;
		values[id] = profile;
		return id;
	}
	string pad(const Expr &e, const string &source) {
		string key = e.at(2) + "/" + e.at(3);
		static const std::set<string> fields = { "size", "drill", "roundrect_rratio", "chamfer_ratio", "chamfer", "rect_delta", "options", "primitives", "padstack" };
		for (auto &part : e.children) {
			if (fields.contains(part.at(0))) {
				key += source.substr(part.start, part.end - part.start);
			}
		}
		if (pad_keys.contains(key)) {
			return pad_keys.at(key);
		}
		Json p = { { "copper", Json::array() }, { "holes", Json::array() }, { "issues", Json::array() }, { "toleranceNm", "250" }, { "fast", false } };
		try {
			Point size = point(e.get("size"));
			string shape = e.at(3);
			if (shape == "rect" || shape == "circle" || shape == "oval" || shape == "roundrect" || shape == "custom") {
				double r = 0;
				if (shape == "circle" || shape == "oval") {
					r = std::min(size.x, size.y) / 2;
				}
				if (shape == "roundrect") {
					r = std::min(size.x, size.y) * double(nm(e.value("roundrect_rratio", "0"))) / 1e6;
					require(r >= 0 && r <= std::min(size.x, size.y) / 2, "Invalid roundrect ratio");
				}
				if (shape == "circle") {
					require(size.x == size.y, "Noncircular circle pad");
				}
				if (shape == "custom") {
					r = e.find("options") && e.get("options").value("anchor") == "rect" ? 0 : std::min(size.x, size.y) / 2;
				}
				p["copper"].push_back(element(rounded(size, r), true, true, 0));
				p["fast"] = shape != "custom" && !e.find("chamfer") && !e.find("padstack");
				if (auto primitives = e.find("primitives")) {
					for (auto &part : primitives->children) {
						try {
							p["copper"].push_back(graphic(part));
						} catch (const Error &error) {
							p["issues"].push_back(error.what());
						}
					}
				}
			} else {
				p["issues"].push_back("Unsupported pad shape: " + shape);
			}
			if (e.find("chamfer")) {
				p["issues"].push_back("Chamfered pad outline is not modeled");
			}
			if (e.find("padstack")) {
				p["issues"].push_back("Layer-specific pad stack is not modeled");
			}
			if (auto drill = e.find("drill")) {
				bool oval = drill->at(1) == "oval";
				Point d{ double(nm(drill->at(oval ? 2 : 1))), double(nm(drill->at(oval ? 3 : 1))) };
				// KiCad's pad position is the drill center. The offset moves copper,
				// not the drill; custom primitives use that same copper-local origin.
				Point offset = drill->find("offset") ? point(drill->get("offset")) : Point{};
				for (auto &el : p["copper"]) {
					for (auto &v : el["points"]) {
						v = pair(Point{ double(nm(v[0].get<string>() + "nm")), double(nm(v[1].get<string>() + "nm")) } + offset);
					}
				}
				if (d.x > 0 && d.y > 0) {
					p["holes"].push_back(element(rounded(d, std::min(d.x, d.y) / 2), true, true, 0));
				}
				if (offset.x != 0 || offset.y != 0) {
					p["fast"] = false;
				}
			}
		} catch (const Error &error) {
			p["issues"].push_back(error.what());
		}
		p["complete"] = p["issues"].empty();
		p["bounds"] = bounds(p["copper"]);
		string id = add(p);
		pad_keys[key] = id;
		return id;
	}
};

inline Json capability(bool supported, const string &reason = "", bool approximate = false) {
	return { { "supported", supported }, { "available", supported }, { "state", supported ? (approximate ? "approximate" : "supported") : "unsupported" }, { "reason", reason } };
}

inline Json footprint_bounds(const Json &fp, const Profiles &profiles) {
	Json all = Json::array();
	double a = double(angle(fp.at("angle"))) / 1e6;
	for (auto &pad : fp.at("pads")) {
		auto &profile = profiles.values.at(pad.at("geometryRef").get<string>());
		Json elements = profile.at("copper");
		for (auto &hole : profile.at("holes")) {
			elements.push_back(hole);
		}
		for (auto &el : elements) {
			auto item = el;
			for (auto &p : item["points"]) {
				Point v{ double(nm(p[0].get<string>() + "nm")), double(nm(p[1].get<string>() + "nm")) };
				v = rotate(v, double(angle(pad.at("angle"))) / 1e6 - a);
				v = v + Point{ double(nm(pad.at("local")[0].get<string>() + "nm")), double(nm(pad.at("local")[1].get<string>() + "nm")) };
				p = pair(v);
			}
			all.push_back(item);
		}
	}
	if (fp.contains("graphicsRef")) {
		for (auto &el : profiles.values.at(fp.at("graphicsRef").get<string>()).at("elements")) {
			all.push_back(el);
		}
	}
	return bounds(all);
}

// All consumers see the same pad-local profiles; only the instance pose changes.
inline void attach(Json &fp, const Expr &e, const string &source, Profiles &profiles, bool group_blocked, bool unsupported_zones) {
	Json graphics = Json::array(), issues = Json::array();
	bool rotate_ok = true, flip_ok = true, internal = true, move_ok = !group_blocked && !unsupported_zones;
	move_ok &= e.value("layer") == "F.Cu" || e.value("layer") == "B.Cu";
	size_t pad_index = 0;
	for (auto &part : e.children) {
		string kind = part.at(0);
		if (kind == "pad") {
			{
				auto &pad = fp["pads"].at(pad_index++);
				string id = profiles.pad(part, source);
				auto &profile = profiles.values.at(id);
				pad["geometryRef"] = id;
				pad["geometryMirrored"] = false;
				pad["geometryBounds"] = profile.at("bounds");
				internal &= profile.at("complete").get<bool>();
				for(string layer:pad.at("layers"))if(layer.starts_with("In")&&layer.ends_with(".Cu"))flip_ok=false;
				if (!profile.at("complete").get<bool>()) {
					for (auto &why : profile.at("issues")) {
						issues.push_back({ { "id", pad.at("id") }, { "reason", why } });
					}
				}
				if (part.find("padstack")) {
					rotate_ok = false;
					flip_ok = false;
				}
				if (!profile.at("complete").get<bool>()) {
					flip_ok = false;
				}
				if (part.find("teardrops") || part.find("zone_layer_connections") || part.find("tenting") || part.find("thermal_bridge_angle")) {
					flip_ok = false;
				}
			}
		} else if (kind.starts_with("fp_") && kind != "fp_text") {
			try {
				auto g = graphic(part);
				g["layer"] = part.value("layer");
				g["net"] = part.value("net");
				graphics.push_back(g);
				if(part.value("layer").starts_with("In")&&part.value("layer").ends_with(".Cu"))flip_ok=false;
			} catch (const Error &error) {
				issues.push_back({ { "id", part.value("uuid") }, { "reason", error.what() }, { "layer", part.value("layer") } });
				rotate_ok = false;
				flip_ok = false;
				if(part.value("layer").ends_with(".Cu"))internal=false;
			}
		} else if (kind == "net_tie_pad_groups") {
			internal=false;issues.push_back({{"id",fp.at("id")},{"reason","Net-tie rules require KiCad DRC"}});
		} else if (kind == "zone" || kind == "image" || kind == "dimension" || kind == "group") {
			issues.push_back({ { "id", part.value("uuid") }, { "reason", "Unmodeled footprint " + kind } });
			move_ok = false;
			rotate_ok = false;
			flip_ok = false;
			internal = false;
		} else if (kind == "property" || kind == "fp_text") {
			if (part.value("layer").ends_with(".Cu")) {
				internal = false;
			}
			if (part.find("at") && (!part.find("effects") || !part.find("layer"))) {
				flip_ok = false;
			}
			if (!part.find("at") && !(kind == "property" && part.at(1).starts_with("ki_"))) {
				rotate_ok = false;
				flip_ok = false;
			}
			if (kind == "fp_text" && part.find("at") && part.find("effects")) {
				auto &effects = part.get("effects");
				auto font = effects.find("font");
				if (font && font->find("size")) {
					auto justify = effects.find("justify");
					string alignment;
					if (justify) {
						for (auto &atom : justify->atoms) {
							if (atom.text != "justify") {
								alignment += atom.text + " ";
							}
						}
					}
					fp["texts"].push_back({ { "text", part.at(2) }, { "local", xy(part.get("at")) }, { "angle", degrees(at_angle(part.get("at"))) }, { "layer", part.value("layer") }, { "height", std::to_string(nm(font->get("size").at(2))) }, { "width", std::to_string(nm(font->value("thickness", "0.15"))) }, { "justify", alignment }, { "visible", !part.find("hide") && part.value("hide") != "yes" }, { "upright", part.value("unlocked") != "yes" && part.value("keep_upright") != "no" } });
				}
			}
		}
	}
	if (!graphics.empty()) {
		fp["graphicsRef"] = profiles.add({ { "elements", graphics }, { "toleranceNm", "250" } });
	}
	fp["geometryMirrored"] = false;
	fp["geometryIssues"] = issues;
	fp["geometryBounds"] = footprint_bounds(fp, profiles);
	string group_reason = group_blocked ? "Unsupported or locked group membership" : (unsupported_zones ? "Unsupported board zones" : "");
	fp["capabilities"] = { { "read", capability(true) }, { "save", capability(true) },
		{ "render", capability(issues.empty(), issues.empty() ? "Curves tessellated within 250 nm plus rounding" : "See geometryIssues", true) },
		{ "move", capability(move_ok, group_reason) },
		{ "rotate", capability(move_ok && rotate_ok, move_ok ? (rotate_ok ? "" : "Unsupported orientation-dependent fields") : group_reason) },
		{ "flip", capability(move_ok && rotate_ok && flip_ok, move_ok ? (flip_ok ? "" : "Unsupported mirror-dependent fields") : group_reason) },
		{ "internalDrc", capability(internal, internal ? "Footprint subset; board-level support is separate" : "Use KiCad DRC for this footprint") },
		{ "kicadDrc", { { "state", "external" }, { "supported", true }, { "available", nullptr }, { "reason", "Check pcb doctor for installed KiCad 9" } } } };
}

// Compare geometry in each instance's local frame, independent of registry IDs
// and the baked mirror used when a saved footprint is parsed again.
inline bool same_path(const Json &a, const Json &b, bool mirror, bool closed) {
	if (a.size() != b.size()) {
		return false;
	}
	auto equal = [&](size_t i, size_t j) {
		for (size_t axis = 0; axis < 2; ++axis) {
			auto x = nm(a[i][axis].get<string>() + "nm");
			auto y = nm(b[j][axis].get<string>() + "nm");
			if (mirror && axis == 1) {
				x = -x;
			}
			if (std::abs(x - y) > 2) {
				return false;
			}
		}
		return true;
	};
	for (size_t start = 0; start < (closed ? b.size() : 1); ++start) {
		for (bool reverse : { false, true }) {
			bool match = true;
			for (size_t i = 0; i < a.size() && match; ++i) {
				size_t j = closed ? (start + (reverse ? b.size() - i : i)) % b.size() : (reverse ? b.size() - 1 - i : i);
				match = equal(i, j);
			}
			if (match) {
				return true;
			}
		}
	}
	return a.empty();
}
inline void verify_elements(const Json &a, const Json &b, bool mirror) {
	require(a.size() == b.size(), "round trip changed geometry elements");
	for (size_t i = 0; i < a.size(); ++i) {
		auto x = a[i], y = b[i];
		require(same_path(x.at("points"), y.at("points"), mirror, x.at("closed")), "round trip changed geometry path");
		x.erase("points");
		y.erase("points");
		if (mirror && x.contains("layer")) {
			x["layer"] = flip_layer(x.at("layer"));
		}
		require(x == y, "round trip changed geometry attributes");
	}
}
inline void verify_and_strip(Json &live, Json &parsed) {
	std::set<string> checked;
	auto &a = live.at("footprints");
	auto &b = parsed.at("footprints");
	require(a.size() == b.size(), "round trip changed footprints");
	for (size_t i = 0; i < a.size(); ++i) {
		bool mirror = a[i].at("geometryMirrored") != b[i].at("geometryMirrored");
		auto verify = [&](const Json &x, const Json &y, const string &key, bool pad) {
			require(x.contains(key) == y.contains(key), "round trip changed geometry presence");
			if (!x.contains(key)) {
				return;
			}
			string id = x.at(key).get<string>() + "/" + y.at(key).get<string>() + (mirror ? "/m" : "");
			if (!checked.insert(id).second) {
				return;
			}
			auto &p = live.at("geometryProfiles").at(x.at(key).get<string>());
			auto &q = parsed.at("geometryProfiles").at(y.at(key).get<string>());
			if (pad) {
				verify_elements(p.at("copper"), q.at("copper"), mirror);
				verify_elements(p.at("holes"), q.at("holes"), mirror);
				require(p.at("issues") == q.at("issues"), "round trip changed geometry support");
			} else {
				verify_elements(p.at("elements"), q.at("elements"), mirror);
			}
		};
		verify(a[i], b[i], "graphicsRef", false);
		require(a[i].at("pads").size() == b[i].at("pads").size(), "round trip changed pads");
		for (size_t j = 0; j < a[i].at("pads").size(); ++j) {
			verify(a[i]["pads"][j], b[i]["pads"][j], "geometryRef", true);
			for (string key : { "geometryRef", "geometryBounds", "geometryMirrored" }) {
				a[i]["pads"][j].erase(key);
				b[i]["pads"][j].erase(key);
			}
		}
		// Edge.Cuts already passed the same geometry verification above. Compare
		// the remaining preview data exactly, without its tessellated instances.
		if (a[i].contains("graphicsRef")) {
			auto &p = live.at("geometryProfiles").at(a[i].at("graphicsRef").get<string>());
			for (auto &g : p.at("elements")) {
				if (g.at("layer") == "Edge.Cuts") {
					live["preview3D"]["edges"].erase(live["preview3D"]["edges"].end() - 1);
					parsed["preview3D"]["edges"].erase(parsed["preview3D"]["edges"].end() - 1);
				}
			}
		}
		for (string key : { "graphicsRef", "geometryBounds", "geometryMirrored" }) {
			a[i].erase(key);
			b[i].erase(key);
		}
	}
}
} // namespace pcb::geometry
