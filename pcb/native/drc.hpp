#pragma once
#include "routing_checks.hpp"

#include <numeric>

namespace pcb::drc {
using routing::Line;
using routing::Point;

// A convex core (point, segment or rotated rectangle) expanded by a disk.
// This represents segments, vias and simple KiCad pads without tessellation.
struct Shape {
	string id, net, label, footprint;
	int layers = 0; // Front = 1, back = 2, plated through = 3.
	double radius = 0;
	std::vector<Line> edges;
	Point low{}, high{};
	bool via = false, track = false;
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
		return edges.size() == 4 && std::all_of(edges.begin(), edges.end(), [p](auto e) { return (e.b - e.a).cross(p - e.a) >= 0; });
	}
	bool touches(Point p, double extra) const {
		return inside(p) || std::any_of(edges.begin(), edges.end(), [&](auto e) { return e.distance(p) <= radius + extra + 1e-5; });
	}
	Json item(Point p) const {
		return { { "id", id }, { "description", label }, { "position", { std::to_string(std::llround(p.x)), std::to_string(std::llround(p.y)) } } };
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
	Gap g;
	for (auto e : s.edges) {
		if (t.inside(e.a)) {
			return { 0, e.a, e.a };
		}
		for (auto f : t.edges) {
			if (s.inside(f.a)) {
				return { 0, f.a, f.a };
			}
			Point u = e.b - e.a, v = f.b - f.a, w = f.a - e.a;
			double det = u.cross(v);
			if (det != 0) {
				double x = w.cross(v) / det, y = w.cross(u) / det;
				if (x >= 0 && x <= 1 && y >= 0 && y <= 1) {
					Point p = e.a + u.scaled(x);
					return { 0, p, p };
				}
			}
			for (auto p : { e.a, e.b }) {
				g.consider(p, nearest(f, p));
			}
			for (auto p : { f.a, f.b }) {
				g.consider(nearest(e, p), p);
			}
		}
	}
	if (g.distance <= s.radius + t.radius + 1e-5) {
		Point p = g.distance > 0 ? g.a + (g.b - g.a).scaled(std::min(s.radius / g.distance, 1.)) : g.a;
		return { 0, p, p };
	}
	auto unit = (g.b - g.a).scaled(1 / g.distance);
	return { g.distance - s.radius - t.radius, g.a + unit.scaled(s.radius), g.b - unit.scaled(t.radius) };
}

inline std::vector<Shape> shapes(const Json &data) {
	require(data.at("routingEnabled") == true && data.at("zones") == 0, "Internal DRC supports two copper layers without zones, groups or arcs. Use KiCad DRC.");
	std::map<string, string> nets;
	for (auto &n : data.at("nets")) {
		nets[n.at("id")] = n.at("name");
	}
	std::vector<Shape> out;
	auto add = [&](Shape s) {
		if (!s.layers) {
			return;
		}
		if (s.net == "0") {
			s.net.clear();
		}
		auto name = nets[s.net];
		s.label += "  [" + (name.empty() ? "no net" : name) + "]  " + (s.layers == 3 ? "F+B" : s.layers == 1 ? "F.Cu"
																											 : "B.Cu");
		s.bounds();
		out.push_back(std::move(s));
	};
	for (auto &fp : data.at("footprints")) {
		for (auto &pad : fp.at("pads")) {
			if (pad.at("kind") == "np_thru_hole") {
				continue;
			}
			require(pad.at("simpleCopper") == true, "Unsupported pad geometry. Use KiCad DRC.");
			routing::Pad p(fp, pad);
			Shape s;
			s.id = pad.at("id");
			s.footprint = fp.at("id");
			s.net = p.net;
			s.label = p.ref;
			s.layers = int(p.front) + 2 * int(p.back);
			require(s.layers != 3 || pad.at("kind") == "thru_hole", "Unsupported multilayer pad. Use KiCad DRC.");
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
	}
	for (auto key : { "segments", "vias" }) {
		for (auto &item : data.at(key)) {
			routing::Stroke stroke(item);
			Shape s;
			s.id = stroke.id;
			s.net = stroke.net;
			s.via = stroke.via;
			s.track = !s.via;
			s.label = s.via ? "Via" : "Track";
			s.layers = s.via ? 3 : stroke.layer == "F.Cu" ? 1
														  : 2;
			s.radius = stroke.radius;
			s.edges = { stroke.line };
			add(std::move(s));
		}
	}
	return out;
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
					if (g.distance == 0 && (a.layers & b.layers)) {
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
	auto all = shapes(board.data);
	std::stable_sort(all.begin(), all.end(), [](auto &a, auto &b) { return a.low.x < b.low.x; });
	Json findings = Json::array();
	auto emit = [&](string kind, string text, Json items, string severity = "error") {
		require(findings.size() < 10000, "Over 10,000 findings. Narrow the check or use KiCad DRC.");
		findings.push_back({ { "type", kind }, { "description", text }, { "severity", severity }, { "items", items } });
	};
	std::map<string, std::vector<size_t>> nets;
	std::vector<int> contact(all.size());
	auto mark = [&](size_t i, const Shape &other) {
		auto &s = all[i];
		if (s.via) {
			contact[i] |= other.layers;
		}
		if (s.track) {
			if (other.touches(s.edges[0].a, s.radius)) {
				contact[i] |= 1;
			}
			if (other.touches(s.edges[0].b, s.radius)) {
				contact[i] |= 2;
			}
		}
	};
	// Sweep only nearby shapes for physical contact and clearance.
	for (size_t i = 0; i < all.size(); ++i) {
		auto &a = all[i];
		if (!a.net.empty()) {
			nets[a.net].push_back(i);
		}
		for (size_t j = i + 1; j < all.size(); ++j) {
			auto &b = all[j];
			if (b.low.x > a.high.x + clearance) {
				break;
			}
			if (!(a.layers & b.layers) || b.low.y > a.high.y + clearance || a.low.y > b.high.y + clearance) {
				continue;
			}
			auto g = gap(a, b);
			if (!a.net.empty() && a.net == b.net) {
				if (g.distance == 0) {
					mark(i, b);
					mark(j, a);
				}
			} else if (g.distance + 1e-5 < clearance) {
				auto actual = Nm(std::floor(g.distance + 1e-5));
				emit("clearance", mm(actual) + " mm < " + mm(clearance) + " mm", { a.item(g.a), b.item(g.b) });
				findings.back()["actual"] = std::to_string(actual);
				findings.back()["required"] = std::to_string(clearance);
			}
		}
	}
	missing_links(all, nets, [&](const Shape &b, const Shape &a, const Gap &g) {
		emit("unconnected", "Missing connection", { b.item(g.a), a.item(g.b) });
	});
	for (size_t i = 0; i < all.size(); ++i) {
		auto &s = all[i];
		if (s.track) {
			for (int bit : { 1, 2 }) {
				if (!(contact[i] & bit)) {
					emit("dangling", "Open track end", { s.item(bit == 1 ? s.edges[0].a : s.edges[0].b) }, "warning");
				}
			}
		}
		if (s.via && contact[i] != 3) {
			emit("dangling", "Via not connected on both layers", { s.item(s.edges[0].a) }, "warning");
		}
	}
	return { { "engine", "internal" }, { "clearance", std::to_string(clearance) }, { "findings", findings } };
}
} // namespace pcb::drc
