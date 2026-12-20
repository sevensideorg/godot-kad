#pragma once
#include "arrange.hpp"

namespace pcb::routing {
// Geometry here is in board nanometres. Only endpoints are quantized. These
// tests concern contact, not project minimum clearance, annular ring or DRC.
struct Point {
	double x, y;
	Point operator-(Point p) const { return { x - p.x, y - p.y }; }
	Point operator+(Point p) const { return { x + p.x, y + p.y }; }
	Point scaled(double t) const { return { x * t, y * t }; }
	double dot(Point p) const { return x * p.x + y * p.y; }
	double cross(Point p) const { return x * p.y - y * p.x; }
	bool operator==(const Point &) const = default;
	Point rotated(Angle a) const {
		double theta = a * (2 * std::numbers::pi / turn);
		double c = std::cos(theta), s = std::sin(theta);
		return { c * x + s * y, c * y - s * x };
	}
};
inline Point read(const Json &p) {
	return { double(component(p, 0)), double(component(p, 1)) };
}
inline double dim(const Json &item, const string &key) {
	return double(nm(item.at(key).get<string>() + "nm"));
}
struct Line {
	Point a, b;
	double distance(Point p) const {
		Point v = b - a;
		double vv = v.dot(v);
		double t = vv > 0 ? std::clamp((p - a).dot(v) / vv, 0., 1.) : 0;
		Point d = (p - a) - v.scaled(t);
		return std::hypot(d.x, d.y);
	}
	double distance(const Line &other) const {
		Point u = b - a, v = other.b - other.a;
		if (u.cross(other.a - a) * u.cross(other.b - a) < 0 && v.cross(a - other.a) * v.cross(b - other.a) < 0) {
			return 0;
		}
		return std::min({ distance(other.a), distance(other.b), other.distance(a), other.distance(b) });
	}
};
inline Point pad_center(const Json &fp, const Json &pad) {
	auto delta = read(pad.at("local")).rotated(angle(fp.at("angle")));
	return read(fp.at("position")) + Point{ std::round(delta.x), std::round(delta.y) };
}
inline Json anchors(const Json &parts) {
	Json points = Json::array();
	for (const auto &fp : parts) {
		for (const auto &pad : fp.at("pads")) {
			auto p = pad_center(fp, pad);
			points.push_back({ { "position", { std::to_string(std::llround(p.x)), std::to_string(std::llround(p.y)) } }, { "net", pad.at("net") }, { "layers", pad.at("layers") }, { "footprint", fp.at("id") }, { "number", pad.at("number") } });
		}
	}
	return points;
}
struct Stroke {
	string id, net, layer;
	Line line;
	double radius;
	bool via;
	explicit Stroke(const Json &item) :
			id(item.at("id")), net(item.at("net")), layer(item.value("layer", "")), via(item.at("kind") == "via") {
		line = via ? Line{ read(item.at("position")), read(item.at("position")) } : Line{ read(item.at("start")), read(item.at("end")) };
		radius = dim(item, via ? "size" : "width") / 2;
	}
};
struct Pad {
	string net, ref;
	bool front = false, back = false;
	Point center, half;
	Angle rotation;
	bool round;
	Pad(const Json &fp, const Json &pad) :
			net(pad.at("net")), ref(fp.at("ref").get<string>() + "." + pad.at("number").get<string>()), center(pad_center(fp, pad)), half(read(pad.at("size")).scaled(.5)), rotation(angle(pad.at("angle"))), round(pad.at("shape") == "circle" || pad.at("shape") == "oval") {
		for (auto &layer : pad.at("layers")) {
			front |= layer == "F.Cu" || layer == "*.Cu" || layer == "F&B.Cu";
			back |= layer == "B.Cu" || layer == "*.Cu" || layer == "F&B.Cu";
		}
	}
	bool touches(const Stroke &s) const {
		if (!((front && (s.via || s.layer == "F.Cu")) || (back && (s.via || s.layer == "B.Cu")))) {
			return false;
		}
		if (s.line.distance(center) > s.radius + std::hypot(half.x, half.y)) {
			return false;
		}
		Line l{ (s.line.a - center).rotated(-rotation), (s.line.b - center).rotated(-rotation) };
		if (round) {
			double r = std::min(half.x, half.y);
			Point axis{ half.x - r, half.y - r };
			return l.distance(Line{ axis.scaled(-1), axis }) <= s.radius + r;
		}
		// Conservative rectangle for rounded rectangles and unusual pad shapes.
		if (std::abs(l.a.x) <= half.x && std::abs(l.a.y) <= half.y) {
			return true;
		}
		Point p{ half.x, -half.y }, q{ -half.x, half.y }, neg = half.scaled(-1);
		return std::min({ l.distance(Line{ neg, p }), l.distance(Line{ p, half }), l.distance(Line{ half, q }), l.distance(Line{ q, neg }) }) <= s.radius;
	}
};

inline void check(const Board &board, const Json &state, const Json &changes) {
	Json delta = state.at("copper");
	std::set<string> changed;
	Json poses = state.at("placements");
	for (const auto &c : changes) {
		string id = c.at("id");
		if (c.contains("afterPose")) {
			poses[id] = c.at("afterPose");
		} else if (c.contains("afterCopper")) {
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
	std::vector<Pad> pads;
	for (auto &src : data.at("footprints")) {
		auto fp = materialize(src, poses.at(src.at("id").get<string>()));
		for (auto &p : fp.at("pads")) {
			pads.emplace_back(fp, p);
		}
	}
	std::vector<Stroke> strokes;
	for (auto field : { "segments", "vias" }) {
		for (auto &item : data.at(field)) {
			strokes.emplace_back(item);
		}
	}
	for (const auto &s : strokes) {
		if (!changed.contains(s.id)) {
			continue;
		}
		for (const auto &other : strokes) {
			if (&s == &other || (!s.via && !other.via && s.layer != other.layer)) {
				continue;
			}
			if (s.via == other.via && ((s.line.a == other.line.a && s.line.b == other.line.b) || (s.line.a == other.line.b && s.line.b == other.line.a))) {
				throw Error(5, "duplicate copper geometry: " + other.id);
			}
			if (s.net != other.net && s.line.distance(other.line) <= s.radius + other.radius) {
				throw Error(5, "different-net copper contact with " + other.id);
			}
		}
		for (const auto &pad : pads) {
			if (pad.net != s.net && pad.touches(s)) {
				throw Error(5, "different-net pad contact with " + pad.ref);
			}
		}
	}
}
} // namespace pcb::routing
