#pragma once
#include "regions.hpp"
#include "routing_checks.hpp"

#include <array>
#include <memory>
#include <numeric>

namespace pcb::drc {
using routing::Line;
using routing::Point;

// A convex core expanded by a disk, or one connected filled polygon.
// The latter uses an edge index for repeated queries against the same board.
struct Shape {
	string id, net, label, footprint, owner;
	int layers = 0; // One bit per copper layer, front to back.
	double radius = 0;
	std::vector<Line> edges;
	Point low{}, high{};
	bool via = false, track = false, pour = false, polygon = false, conductive = true;
	double error = 0;
	Point location{}, start{}, finish{};
	double outerRadius = 0;
	std::shared_ptr<Shape> inner;
	regions::Loops contours;
	regions::Loops plated_bores;
	double clearance = 0;
	struct Node {
		Point lo, hi;
		size_t start, end, right = 0;
	};
	std::vector<Node> index;

	void partition(size_t first, size_t end) {
		Node node{ edges[first].a, edges[first].a, first, end };
		for (size_t i = first; i < end; ++i) {
			for (Point p : { edges[i].a, edges[i].b }) {
				node.lo.x = std::min(node.lo.x, p.x);
				node.lo.y = std::min(node.lo.y, p.y);
				node.hi.x = std::max(node.hi.x, p.x);
				node.hi.y = std::max(node.hi.y, p.y);
			}
		}
		const size_t slot = index.size();
		index.push_back(node);
		if (end - first > 12) {
			const bool x = node.hi.x - node.lo.x > node.hi.y - node.lo.y;
			auto mid = (first + end) / 2;
			std::nth_element(edges.begin() + first, edges.begin() + mid, edges.begin() + end, [x](Line a, Line b) {
				return x ? a.a.x + a.b.x < b.a.x + b.b.x : a.a.y + a.b.y < b.a.y + b.b.y;
			});
			partition(first, mid);
			index[slot].right = index.size();
			partition(mid, end);
		}
	}

	template <typename Visit>
	void visit(Point lo, Point hi, const double &margin, const Visit &fn, size_t slot = 0) const {
		if (index.empty()) {
			for (auto edge : edges) {
				fn(edge);
			}
			return;
		}
		auto &n = index[slot];
		if (n.lo.x > hi.x + margin || n.hi.x < lo.x - margin || n.lo.y > hi.y + margin || n.hi.y < lo.y - margin) {
			return;
		}
		if (n.right) {
			visit(lo, hi, margin, fn, slot + 1);
			visit(lo, hi, margin, fn, n.right);
		} else {
			for (size_t i = n.start; i < n.end; ++i) {
				fn(edges[i]);
			}
		}
	}
	void bounds() {
		low = high = edges[0].a;
		for (const auto &e : edges) {
			for (auto p : { e.a, e.b }) {
				low.x = std::min(low.x, p.x);
				low.y = std::min(low.y, p.y);
				high.x = std::max(high.x, p.x);
				high.y = std::max(high.y, p.y);
			}
		}
		low = low - Point{ radius, radius };
		high = high + Point{ radius, radius };
	}
	bool inside(Point p) const {
		if (pour || polygon) {
			bool odd = false;
			visit(p, { high.x, p.y }, 0., [&](Line e) {
				if ((e.a.y > p.y) != (e.b.y > p.y) && p.x < e.a.x + (p.y - e.a.y) * (e.b.x - e.a.x) / (e.b.y - e.a.y)) {
					odd = !odd;
				}
			});
			return odd;
		}
		return edges.size() == 4 && edges.back().b == edges.front().a && std::all_of(edges.begin(), edges.end(), [p](auto e) { return (e.b - e.a).cross(p - e.a) >= 0; });
	}
	bool touches(Point p, double extra) const {
		return inside(p) || std::any_of(edges.begin(), edges.end(), [&](auto e) { return e.distance(p) <= radius + extra + 1e-5; });
	}
	Json item(Point p) const {
		return { { "id", owner.empty() ? id : owner }, { "description", label }, { "position", { std::to_string(std::llround(p.x)), std::to_string(std::llround(p.y)) } } };
	}
};

struct Gap {
	double distance = std::numeric_limits<double>::infinity();
	Point a{}, b{};
	void consider(Point x, Point y) {
		Point d = x - y;
		double length = std::hypot(d.x, d.y);
		if (length < distance) {
			distance = length;
			a = x;
			b = y;
		}
	}
};

inline Point nearest(Line l, Point p) {
	Point d = l.b - l.a;
	return d.dot(d) == 0 ? l.a : l.a + d.scaled(std::clamp(d.dot(p - l.a) / d.dot(d), 0., 1.));
}

inline Gap gap(const Shape &s, const Shape &t) {
	if (s.pour && (!t.pour || s.edges.size() > t.edges.size())) {
		auto result = gap(t, s);
		std::swap(result.a, result.b);
		return result;
	}
	// Connected shapes with no crossing edges can intersect only by containment.
	for (auto &e : s.edges) {
		if (t.inside(e.a)) {
			return { 0, e.a, e.a };
		}
	}
	for (auto &e : t.edges) {
		if (s.inside(e.a)) {
			return { 0, e.a, e.a };
		}
	}
	Gap g;
	for (auto e : s.edges) {
		t.visit({ std::min(e.a.x, e.b.x), std::min(e.a.y, e.b.y) },
				{ std::max(e.a.x, e.b.x), std::max(e.a.y, e.b.y) }, g.distance, [&](Line f) {
					Point u = e.b - e.a, v = f.b - f.a, w = f.a - e.a;
					double det = u.cross(v);
					if (det != 0) {
						double x = w.cross(v) / det, y = w.cross(u) / det;
						if (x >= 0 && x <= 1 && y >= 0 && y <= 1) {
							Point p = e.a + u.scaled(x);
							g = { 0, p, p };
							return;
						}
					}
					for (auto p : { e.a, e.b }) {
						g.consider(p, nearest(f, p));
					}
					for (auto p : { f.a, f.b }) {
						g.consider(nearest(e, p), p);
					}
				});
		if (g.distance == 0) {
			return g;
		}
	}
	if (g.distance <= s.radius + t.radius + 1e-5) {
		Point p = g.distance > 0 ? g.a + (g.b - g.a).scaled(std::min(s.radius / g.distance, 1.)) : g.a;
		return { 0, p, p };
	}
	auto unit = (g.b - g.a).scaled(1 / g.distance);
	return { g.distance - s.radius - t.radius, g.a + unit.scaled(s.radius), g.b - unit.scaled(t.radius) };
}

inline bool loop_contains(const regions::Loop &loop, Point point) {
	bool odd = false;
	for (size_t i = 0; i < loop.size(); ++i) {
		auto a = loop[i], b = loop[(i + 1) % loop.size()];
		if ((a.y > point.y) != (b.y > point.y) && point.x < a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)) {
			odd = !odd;
		}
	}
	return odd;
}

inline bool outer_contains(const Shape &s, Point point) {
	return s.polygon && !s.contours.empty() && loop_contains(s.contours.front(), point);
}

inline double safe_distance(const Shape &a, const Shape &b, const Gap &g) {
	return std::max(0., g.distance - a.error - b.error);
}
inline bool contact(const Shape &a, const Shape &b, const Gap &g) {
	if (!(a.layers & b.layers) || !a.conductive || !b.conductive || g.distance > a.error + b.error) {
		return false;
	}
	if (!a.error && !b.error) {
		return g.distance == 0;
	}
	if ((a.error && !a.inner) || (b.error && !b.inner)) {
		return false;
	}
	return gap(a.inner ? *a.inner : a, b.inner ? *b.inner : b).distance == 0;
}
inline bool endpoint_contact(const Shape &source, const Shape &other, Point p) {
	if (source.via) {
		return contact(source, other, gap(source, other));
	}
	Shape probe;
	probe.edges = { { p, p } };
	probe.radius = source.radius;
	probe.layers = source.layers;
	probe.bounds();
	bool landing = outer_contains(other, p) || std::any_of(other.plated_bores.begin(), other.plated_bores.end(), [&](const auto &loop) { return loop_contains(loop, p); });
	return contact(probe, other, gap(probe, other)) || (landing && contact(source, other, gap(source, other)));
}

inline void polygon(Shape &s, const regions::Loops &contours, bool inner = false) {
	s.polygon = true;
	s.contours = contours;
	s.radius = 0;
	s.edges.clear();
	s.index.clear();
	for (auto &loop : contours) {
		for (size_t i = 0; i < loop.size(); ++i) {
			auto a = loop[i], b = loop[(i + 1) % loop.size()];
			s.edges.push_back({ { a.x, a.y }, { b.x, b.y } });
		}
	}
	require(!s.edges.empty(), "Empty copper polygon");
	s.partition(0, s.edges.size());
	s.bounds();
	if (s.error > 0 && !inner) {
		auto inset = regions::inset(contours, s.error + 2);
		if (!inset.empty()) {
			s.inner = std::make_shared<Shape>();
			polygon(*s.inner, inset, true);
		}
	}
}

inline Json coverage(const Json &data) {
	Json untested = Json::array();
	for (auto &fp : data.at("footprints")) {
		if (fp.at("capabilities").at("internalDrc").at("supported") != true) {
			untested.push_back({ { "id", fp.at("id") }, { "reason", fp.at("capabilities").at("internalDrc").at("reason") } });
		}
	}
	for (string key : { "boardGeometryIssues", "unsupportedCopper" }) {
		for (auto &item : data.value(key, Json::array())) {
			untested.push_back(item);
		}
	}
	if (data.at("routingEnabled") != true) {
		untested.push_back({ { "id", "board" }, { "reason", "Unsupported layer stack" } });
	}
	if (data.at("zones") != 0 && data.at("zonesEnabled") != true) {
		untested.push_back({ { "id", "zones" }, { "reason", "Unsupported zone geometry" } });
	}
	bool pending = data.value("zoneFillRequired", false);
	return { { "supported", untested.empty() }, { "available", untested.empty() && !pending }, { "complete", untested.empty() && !pending }, { "untested", untested }, { "refillRequired", pending }, { "scope", "planar copper contact, clearance and drill obstacles" }, { "excluded", { "annular ring", "board edge", "solder mask", "custom KiCad rules" } }, { "profileToleranceNm", "500" } };
}

// Editable zone fills are regenerated after routing. Their old cached copper
// must not block the new track which will create its clearance void.
inline Json routing_scene(Json data) {
	for (auto &zone : data["zoneItems"]) {
		if (zone.at("editable") == true) {
			zone["filled"] = false;
			zone["fills"] = Json::array();
		}
	}
	return data;
}

inline std::vector<Shape> shapes(const Json &data, bool include_pours = false) {
	require(data.at("routingEnabled") == true && (include_pours || data.at("zones") == 0), "Unsupported geometry for internal checks. Use KiCad DRC.");
	require(data.value("boardGeometryIssues", Json::array()).empty(), "Unsupported board copper graphic. See boardGeometryIssues and use KiCad DRC.");
	require(data.value("unsupportedCopper", Json::array()).empty(), "Unsupported via geometry. See unsupportedCopper and use KiCad DRC.");
	require(data.at("zones") == 0 || data.at("zonesEnabled") == true, "Unsupported zone geometry. Use KiCad DRC.");
	std::map<string, string> nets;
	for (auto &n : data.at("nets")) {
		nets[n.at("id")] = n.at("name");
	}
	auto rules = design::by_net(data);
	const auto &layers = data.at("stackup").at("layers");
	std::vector<Shape> out;
	auto add = [&](Shape s) {
		if (!s.layers) {
			return;
		}
		if (s.net == "0") {
			s.net.clear();
		}
		if (rules.contains(s.net)) {
			s.clearance = std::max(s.clearance, routing::dim(rules.at(s.net), "clearance"));
		}
		auto name = nets[s.net];
		s.label += "  [" + (name.empty() ? "no net" : name) + "]  " + (std::has_single_bit(unsigned(s.layers)) ? layers.at(std::countr_zero(unsigned(s.layers))).get<string>() : "Through");
		s.bounds();
		out.push_back(std::move(s));
	};
	std::map<string, regions::Islands> cached;
	auto profiles = [&](Shape base, const Json &instance, Point origin, Angle rotation) {
		string ref = instance.at("geometryRef");
		if (!cached.contains(ref)) {
			cached[ref] = regions::profile(data.at("geometryProfiles").at(ref));
		}
		bool mirror = instance.value("geometryMirrored", false);
		for (auto &island : cached.at(ref)) {
			regions::Loops world = island;
			for (auto &loop : world) {
				for (auto &p : loop) {
					auto q = Point{ p.x, mirror ? -p.y : p.y }.rotated(rotation) + origin;
					p = { q.x, q.y };
				}
			}
			auto shape = base;
			shape.error = 500;
			polygon(shape, world);
			add(std::move(shape));
		}
	};
	auto drill = [&](Shape base, const Json &profile, const string &ref, Point center, Angle rotation, bool mirror = false) {
		if (profile.at("holes").empty()) {
			return;
		}
		string key = ref + "/drill";
		if (!cached.contains(key)) {
			cached[key] = regions::profile({ { "elements", profile.at("holes") } });
		}
		base.owner = base.id;
		base.id += "/drill";
		base.label += " drill";
		base.conductive = false;
		base.via = false;
		base.track = false;
		profiles(base, { { "geometryRef", key }, { "geometryMirrored", mirror } }, center, rotation);
	};
	for (auto &fp : data.at("footprints")) {
		if (fp.contains("capabilities")) {
			require(fp.at("capabilities").at("internalDrc").at("supported") == true, "Unsupported copper on footprint " + fp.at("id").get<string>() + ". Use KiCad DRC.");
		}
		for (auto &pad : fp.at("pads")) {
			if (pad.at("kind") == "np_thru_hole") {
				string ref = pad.at("geometryRef").get<string>() + "/drill";
				if (!cached.contains(ref)) {
					cached[ref] = regions::profile({ { "elements", data.at("geometryProfiles").at(pad.at("geometryRef").get<string>()).at("holes") } });
				}
				auto proxy = pad;
				proxy["geometryRef"] = ref;
				Shape base;
				base.id = pad.at("id");
				base.footprint = fp.at("id");
				base.label = fp.at("ref").get<string>() + " non-plated drill";
				base.layers = stackup::mask(layers, "*.Cu");
				base.conductive = false;
				profiles(base, proxy, routing::pad_center(fp, pad), angle(pad.at("angle")));
				continue;
			}
			routing::Pad p(fp, pad, layers);
			if (!pad.at("drillSize").is_null()) {
				Shape base;
				base.id = pad.at("id");
				base.footprint = fp.at("id");
				base.net = p.net;
				base.label = p.ref;
				base.layers = stackup::mask(layers, "*.Cu");
				drill(base, data.at("geometryProfiles").at(pad.at("geometryRef").get<string>()), pad.at("geometryRef"), p.center, p.rotation, pad.value("geometryMirrored", false));
			}
			if (pad.at("simpleCopper") != true || !pad.at("drillSize").is_null()) {
				Shape base;
				base.id = pad.at("id");
				base.footprint = fp.at("id");
				base.net = p.net;
				base.label = p.ref;
				base.layers = p.layers;
				if (pad.at("kind") == "thru_hole") {
					// Endpoints may lie inside a plated bore. Still require the
					// actual track body to touch the annulus; copper floating in
					// an empty hole is not a connection.
					for (auto &hole : data.at("geometryProfiles").at(pad.at("geometryRef").get<string>()).at("holes")) {
						regions::Loop loop;
						for (auto &v : hole.at("points")) {
							Point local{ double(nm(v[0].get<string>() + "nm")), double(nm(v[1].get<string>() + "nm")) };
							auto q = Point{ local.x, pad.value("geometryMirrored", false) ? -local.y : local.y }.rotated(p.rotation) + p.center;
							loop.push_back({ q.x, q.y });
						}
						base.plated_bores.push_back(std::move(loop));
					}
					profiles(base, pad, p.center, p.rotation);
				} else {
					for (size_t layer = 0; layer < layers.size(); ++layer) {
						if (p.layers & (1 << layer)) {
							base.layers = 1 << layer;
							profiles(base, pad, p.center, p.rotation);
						}
					}
				}
				continue;
			}
			Shape s;
			s.id = pad.at("id");
			s.footprint = fp.at("id");
			s.net = p.net;
			s.label = p.ref;
			s.layers = p.layers;
			require(std::popcount(unsigned(s.layers)) <= 1 || pad.at("kind") == "thru_hole", "Unsupported multilayer pad. Use KiCad DRC.");
			double r = std::min(p.half.x, p.half.y);
			if (p.round) {
				s.radius = r;
			}
			if (pad.at("shape") == "roundrect") {
				double ratio = double(nm(pad.at("roundRatio").get<string>())) / 1e6;
				require(ratio >= 0 && ratio <= 0.5, "Invalid roundrect radius");
				s.radius = 2 * r * ratio;
			}
			auto h = p.half - Point{ s.radius, s.radius };
			auto pt = [&](double x, double y) { return p.center + Point{ x, y }.rotated(p.rotation); };
			if (h.x == 0 || h.y == 0) {
				s.edges.push_back({ pt(-h.x, -h.y), pt(h.x, h.y) });
			} else {
				Point a = pt(-h.x, -h.y), b = pt(h.x, -h.y), c = pt(h.x, h.y), d = pt(-h.x, h.y);
				s.edges = { { a, b }, { b, c }, { c, d }, { d, a } };
			}
			add(std::move(s));
		}
		if (fp.contains("graphicsRef")) {
			auto &elements = data.at("geometryProfiles").at(fp.at("graphicsRef").get<string>()).at("elements");
			for (size_t i = 0; i < elements.size(); ++i) {
				auto g = elements[i];
				string layer = g.at("layer");
				if (fp.value("geometryMirrored", false)) {
					layer = flip_layer(layer);
				}
				if (!layer.ends_with(".Cu")) {
					continue;
				}
				string ref = fp.at("graphicsRef").get<string>() + "/" + std::to_string(i);
				if (!cached.contains(ref)) {
					cached[ref] = regions::profile({ { "elements", Json::array({ g }) } });
				}
				Shape base;
				base.id = fp.at("id");
				base.footprint = base.id;
				base.label = fp.at("ref").get<string>() + " copper graphic";
				base.net = g.value("net", "");
				base.layers = stackup::mask(layers, layer);
				for (auto &island : cached.at(ref)) {
					auto world = island;
					for (auto &loop : world) {
						for (auto &p : loop) {
							auto q = Point{ p.x, fp.value("geometryMirrored", false) ? -p.y : p.y }.rotated(angle(fp.at("angle"))) + routing::read(fp.at("position"));
							p = { q.x, q.y };
						}
					}
					auto shape = base;
					shape.error = 500;
					polygon(shape, world);
					add(std::move(shape));
				}
			}
		}
	}
	for (auto key : { "segments", "vias" }) {
		for (auto &item : data.at(key)) {
			require(item.value("supported", true), "Unsupported via geometry: " + item.at("id").get<string>());
			routing::Stroke stroke(item, layers);
			if (stroke.via) {
				double size = routing::dim(item, "size"), diameter = routing::dim(item, "drill");
				require(size > diameter && diameter > 0, "Invalid through-via annulus: " + item.at("id").get<string>());
				string ref = "via/" + item.at("size").get<string>() + "/" + item.at("drill").get<string>();
				Json profile = { { "copper", Json::array({ geometry::element(geometry::rounded({ size, size }, size / 2), true, true, 0) }) }, { "holes", Json::array({ geometry::element(geometry::rounded({ diameter, diameter }, diameter / 2), true, true, 0) }) } };
				if (!cached.contains(ref)) {
					cached[ref] = regions::profile(profile);
				}
				Shape base;
				base.id = stroke.id;
				base.net = stroke.net;
				base.via = true;
				base.location = stroke.line.a;
				base.outerRadius = stroke.radius;
				base.label = "Via";
				base.layers = stroke.layers;
				profiles(base, { { "geometryRef", ref } }, stroke.line.a, 0);
				drill(base, profile, ref, stroke.line.a, 0);
				continue;
			}
			Shape s;
			s.id = stroke.id;
			s.net = stroke.net;
			s.via = stroke.via;
			s.track = !s.via;
			s.label = s.via ? "Via" : "Track";
			s.layers = stroke.layers;
			s.radius = stroke.radius;
			s.edges = { stroke.line };
			s.start = stroke.line.a;
			s.finish = stroke.line.b;
			add(std::move(s));
		}
	}
	if (data.contains("boardGraphicsRef")) {
		for (auto &g : data.at("geometryProfiles").at(data.at("boardGraphicsRef").get<string>()).at("elements")) {
			Shape base;
			base.id = g.at("id");
			base.net = g.at("net");
			base.label = "Board copper graphic";
			base.layers = stackup::mask(layers, g.at("layer"));
			for (auto &island : regions::profile({ { "elements", Json::array({ g }) } })) {
				auto shape = base;
				shape.error = 500;
				polygon(shape, island);
				add(std::move(shape));
			}
		}
	}
	for (auto &item : data.at("preview3D").at("arcs")) {
		Shape shape;
		shape.id = item.at("id");
		shape.net = item.at("net");
		shape.layers = stackup::mask(layers, item.at("layer"));
		shape.radius = routing::dim(item, "width") / 2;
		shape.label = "Arc track";
		shape.track = true;
		shape.error = 250;
		auto &p = item.at("points");
		auto pt = [](const Json &v) {auto q=routing::read(v);return geometry::Point{q.x,q.y}; };
		auto points = geometry::arc(pt(p[0]), pt(p[1]), pt(p[2]));
		shape.start = { points.front().x, points.front().y };
		shape.finish = { points.back().x, points.back().y };
		for (size_t i = 1; i < points.size(); ++i) {
			shape.edges.push_back({ { points[i - 1].x, points[i - 1].y }, { points[i].x, points[i].y } });
		}
		if (shape.radius > shape.error) {
			shape.inner = std::make_shared<Shape>(shape);
			shape.inner->error = 0;
			shape.inner->radius -= shape.error;
			shape.inner->bounds();
		}
		shape.partition(0, shape.edges.size());
		add(std::move(shape));
	}
	if (include_pours) {
		for (const auto &zone : data.at("zoneItems")) {
			if (!zone.at("editable").get<bool>() || !zone.at("filled").get<bool>()) {
				continue;
			}
			for (const auto &fill : zone.at("fills")) {
				Shape s;
				s.pour = true;
				s.id = zone.at("id");
				s.net = zone.at("net");
				s.layers = stackup::mask(layers, zone.at("layer"));
				s.clearance = routing::dim(zone, "clearance");
				s.label = "Zone";
				// KiCad joins hole contours with retraced bridges. Cancel
				// opposite edges before measuring distance to the boundary.
				const auto &points = fill.at("points");
				std::map<std::array<double, 4>, Line> unique;
				auto a = routing::read(points.back());
				for (const auto &point : points) {
					auto b = routing::read(point);
					if (a != b && !unique.erase({ b.x, b.y, a.x, a.y })) {
						unique[{ a.x, a.y, b.x, b.y }] = { a, b };
					}
					a = b;
				}
				require(unique.size() >= 3, "Invalid copper polygon. Refill zones.");
				for (auto &entry : unique) {
					s.edges.push_back(entry.second);
				}
				s.partition(0, s.edges.size());
				add(std::move(s));
			}
		}
	}
	return out;
}

} // namespace pcb::drc
namespace pcb::routing {
inline void check(const Board &board, const Json &state, const Json &changes) {
	Json delta = state.at("copper"), poses = state.at("placements");
	std::set<string> changed;
	for (auto &c : changes) {
		string id = c.at("id");
		if (c.contains("afterPose")) {
			poses[id] = c.at("afterPose");
		}
		if (c.contains("afterCopper")) {
			board.copper.put(delta, id, c.at("afterCopper"));
			if (!c.at("afterCopper").is_null()) {
				changed.insert(id);
			}
		}
	}
	if (changed.empty()) {
		return;
	}
	auto data = board.data;
	board.copper.inspect(data, delta);
	data["zoneItems"] = state.at("pours");
	data["design"] = state.at("design");
	for (auto &fp : data["footprints"]) {
		fp = materialize(fp, poses.at(fp.at("id").get<string>()));
	}
	auto all = drc::shapes(drc::routing_scene(std::move(data)), true);
	for (auto &a : all) {
		if (changed.contains(a.id)) {
			for (auto &b : all) {
				if (&a == &b || !(a.layers & b.layers)) {
					continue;
				}
				if (a.via && b.via && a.location == b.location) {
					throw Error(5, "duplicate copper geometry: " + b.id);
				}
				if (a.track == b.track && a.via == b.via && a.edges.size() == 1 && b.edges.size() == 1 && ((a.edges[0].a == b.edges[0].a && a.edges[0].b == b.edges[0].b) || (a.edges[0].a == b.edges[0].b && a.edges[0].b == b.edges[0].a))) {
					throw Error(5, "duplicate copper geometry: " + b.id);
				}
				if (a.net != b.net && drc::safe_distance(a, b, drc::gap(a, b)) <= 0) {
					throw Error(5, "different-net copper contact with " + b.id);
				}
			}
		}
	}
}
} // namespace pcb::routing
namespace pcb::drc {

struct ContactGroups {
	std::vector<size_t> parents;
	ContactGroups(size_t size) :
			parents(size) { std::iota(parents.begin(), parents.end(), 0); }
	size_t root(size_t i) {
		while (parents[i] != i) {
			parents[i] = parents[parents[i]];
			i = parents[i];
		}
		return i;
	}
	bool join(size_t a, size_t b) {
		a = root(a);
		b = root(b);
		if (a == b) {
			return false;
		}
		parents[a] = b;
		return true;
	}
};

struct Components {
	size_t count;
	bool complete = true;
};
// Island counts need only physical contacts. Do not compute the nearest gap
// between every pair as the ratsnest's spanning tree does.
inline Components components(const std::vector<Shape> &all, std::vector<size_t> ids, size_t &work) {
	std::stable_sort(ids.begin(), ids.end(), [&](size_t a, size_t b) { return all[a].low.x < all[b].low.x; });
	ContactGroups groups(ids.size());
	Components result{ ids.size() };
	double error = 0;
	for (auto i : ids) {
		error = std::max(error, all[i].error);
	}
	for (size_t i = 0; i < ids.size(); ++i) {
		for (size_t j = i + 1; j < ids.size(); ++j) {
			auto &a = all[ids[i]], &b = all[ids[j]];
			double margin = a.error + b.error;
			if (b.low.x > a.high.x + 2 * error) {
				break;
			}
			require(++work <= 2000000, "Connectivity impact exceeds pair budget");
			if (!(a.layers & b.layers) || b.low.y > a.high.y + margin || a.low.y > b.high.y + margin) {
				continue;
			}
			auto g = gap(a, b);
			if (contact(a, b, g)) {
				if (groups.join(i, j)) {
					--result.count;
				}
			} else if (margin > 0 && g.distance <= margin) {
				result.complete = false;
			}
		}
	}
	return result;
}

template <typename Callback>
inline void missing_links(const std::vector<Shape> &all, const std::map<string, std::vector<size_t>> &nets, Callback link) {
	// Prim's tree over each net. Give conducting contacts priority over all
	// gaps, including coincident shapes on separate layers. The remaining
	// edges give exactly k-1 missing links between k conductive islands.
	for (auto &[net, ids] : nets) {
		size_t n = ids.size();
		std::vector<bool> used(n);
		std::vector<Gap> best(n);
		std::vector<size_t> from(n);
		size_t next = 0;
		for (size_t k = 0; k < n; ++k) {
			size_t i = next;
			used[i] = true;
			auto &a = all[ids[i]];
			if (k && best[i].distance >= 0) {
				auto &b = all[ids[from[i]]];
				auto &g = best[i];
				link(b, a, g);
			}
			double minimum = std::numeric_limits<double>::infinity();
			for (size_t j = 0; j < n; ++j) {
				if (used[j]) {
					continue;
				}
				auto &b = all[ids[j]];
				auto &old = best[j];
				double bound = std::max({ 0., a.low.x - b.high.x, b.low.x - a.high.x, a.low.y - b.high.y, b.low.y - a.high.y });
				if (bound <= old.distance + 1e-5) {
					Gap g = gap(a, b);
					if (contact(a, b, g)) {
						g.distance = -1;
					}
					if (g.distance < old.distance) {
						old = g;
						from[j] = i;
					}
				}
				if (old.distance < minimum) {
					minimum = old.distance;
					next = j;
				}
			}
		}
	}
}

inline Json check(const Board &board, Nm clearance) {
	require(clearance > 0 && clearance <= 2147483647, "Clearance must be positive and within range", 2);
	auto all = shapes(board.data, true);
	std::stable_sort(all.begin(), all.end(), [](auto &a, auto &b) { return a.low.x < b.low.x; });
	Json findings = Json::array();
	auto emit = [&](string kind, string text, Json items, string severity = "error") {
		require(findings.size() < 10000, "Over 10,000 findings. Narrow the check or use KiCad DRC.");
		findings.push_back({ { "type", kind }, { "description", text }, { "severity", severity }, { "items", items } });
	};
	std::map<string, std::vector<size_t>> nets;
	std::vector<int> contact(all.size());
	ContactGroups groups(all.size());
	auto mark = [&](size_t i, const Shape &other) {
		auto &s = all[i];
		if (s.via) {
			contact[i] |= other.layers;
		}
		if (s.track) {
			if (endpoint_contact(s, other, s.start)) {
				contact[i] |= 1;
			}
			if (endpoint_contact(s, other, s.finish)) {
				contact[i] |= 2;
			}
		}
	};
	size_t uncertain = 0;
	double horizon = double(clearance);
	for (auto &item : all) {
		horizon = std::max(horizon, item.clearance + 2 * item.error);
	}
	// Sweep only nearby shapes for physical contact and clearance.
	for (size_t i = 0; i < all.size(); ++i) {
		auto &a = all[i];
		if (!a.net.empty() && a.conductive) {
			nets[a.net].push_back(i);
		}
		for (size_t j = i + 1; j < all.size(); ++j) {
			auto &b = all[j];
			if (b.low.x > a.high.x + horizon) {
				break;
			}
			Nm minimum = std::max({ clearance, Nm(a.clearance), Nm(b.clearance) });
			if (!(a.layers & b.layers) || b.low.y > a.high.y + minimum + a.error + b.error || a.low.y > b.high.y + minimum + a.error + b.error) {
				continue;
			}
			auto g = gap(a, b);
			bool certain_contact = pcb::drc::contact(a, b, g);
			bool uncertain_contact = (a.conductive && b.conductive && a.error + b.error > 0 && g.distance <= a.error + b.error && !certain_contact);
			if (uncertain_contact) {
				emit("other", "Contact lies within geometry tolerance", { a.item(g.a), b.item(g.b) }, "warning");
				findings.back()["rule"] = "geometry_tolerance";
				++uncertain;
			}
			if (!a.net.empty() && a.net == b.net) {
				if (certain_contact) {
					groups.join(i, j);
					mark(i, b);
					mark(j, a);
				}
			} else if (safe_distance(a, b, g) + 1e-5 < minimum) {
				bool boundary = g.distance + a.error + b.error >= minimum;
				auto actual = Nm(std::floor(g.distance + 1e-5));
				emit((!a.conductive || !b.conductive) ? "other" : "clearance", boundary ? "Clearance is within geometry tolerance of " + mm(minimum) + " mm" : mm(actual) + " mm < " + mm(minimum) + " mm", { a.item(g.a), b.item(g.b) }, boundary ? "warning" : "error");
				if (a.error + b.error > 0) {
					findings.back()["possibleActual"] = Json::array({ std::to_string(Nm(std::floor(safe_distance(a, b, g)))), std::to_string(Nm(std::ceil(g.distance + a.error + b.error))) });
				}
				if (!a.conductive || !b.conductive) {
					findings.back()["rule"] = "copper_drill";
				}
				if (boundary) {
					findings.back()["rule"] = "geometry_tolerance";
					++uncertain;
				}
				findings.back()["actual"] = std::to_string(actual);
				findings.back()["required"] = std::to_string(minimum);
			}
		}
	}
	missing_links(all, nets, [&](const Shape &b, const Shape &a, const Gap &g) {
		bool boundary = (a.layers & b.layers) && a.error + b.error > 0 && g.distance <= a.error + b.error;
		emit("unconnected", boundary ? "Unverified contact within geometry tolerance" : "Missing connection", { b.item(g.a), a.item(g.b) }, boundary ? "warning" : "error");
		if (boundary) {
			findings.back()["rule"] = "geometry_tolerance";
		}
	});
	for (size_t i = 0; i < all.size(); ++i) {
		auto &s = all[i];
		if (s.track) {
			for (int bit : { 1, 2 }) {
				if (!(contact[i] & bit)) {
					Point endpoint = bit == 1 ? s.start : s.finish;
					bool landed = false;
					for (size_t j = 0; j < all.size() && !landed; ++j) {
						auto &pad = all[j];
						if ((pad.layers & s.layers) && groups.root(i) == groups.root(j)) {
							landed = std::any_of(pad.plated_bores.begin(), pad.plated_bores.end(), [&](const auto &loop) { return loop_contains(loop, endpoint); });
						}
					}
					if (!landed) {
						emit("dangling", "Open track end", { s.item(endpoint) }, "warning");
					}
				}
			}
		}
		if (s.via && std::popcount(unsigned(contact[i])) < 2) {
			emit("dangling", "Via connected on fewer than two layers", { s.item(s.location) }, "warning");
		}
	}
	auto checked = coverage(board.data);
	checked["complete"] = checked.at("complete") == true && uncertain == 0;
	checked["uncertain"] = uncertain;
	return { { "engine", "internal" }, { "clearance", std::to_string(clearance) }, { "findings", findings }, { "coverage", checked } };
}
} // namespace pcb::drc
