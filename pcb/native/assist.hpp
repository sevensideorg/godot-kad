#pragma once
#include "drc.hpp"

namespace pcb::assist {
using drc::Shape;
using routing::Line;
using routing::Point;
using Path = std::vector<Point>;

inline Json coord(Point p) {
	return Json::array({ std::to_string(Nm(p.x)) + "nm", std::to_string(Nm(p.y)) + "nm" });
}

// Bound the search to one channel on either side of the blocking geometry.
// Test every replacement against the full scene before offering a diff.
struct Router {
	std::vector<Shape> scene;
	std::vector<mechanical::Corner> outline;
	double minimum;

	Router(const Json &data, double gap) :
			scene(drc::shapes(drc::routing_scene(data), true)), minimum(gap) {
		auto &items = data.at("mechanical");
		require(data.at("mechanicalEnabled") == true && items.contains("outline"), "Assisted routing requires a supported closed outline");
		outline = mechanical::corners(items.at("outline"));
		for (auto &[id, item] : items.items()) {
			if (id == "outline") {
				continue;
			}
			Shape hole;
			hole.layers = -1;
			auto p = routing::read(item.at("position"));
			if (item.at("kind") == "hole") {
				hole.edges = { { p, p } };
				hole.radius = routing::dim(item, "diameter") / 2;
			} else {
				auto q = p + routing::read(item.at("size"));
				Point x{ q.x, p.y }, y{ p.x, q.y };
				hole.edges = { { p, x }, { x, q }, { q, y }, { y, p } };
			}
			hole.bounds();
			scene.push_back(std::move(hole));
		}
	}
	double margin(const Shape &a, const Shape &b) const { return std::max({ minimum, a.clearance, b.clearance }); }
	bool blocks(const Shape &a, const Shape &b) const {
		if (!(a.layers & b.layers) || a.net == b.net) {
			return false;
		}
		double m = margin(a, b);
		return a.low.x < b.high.x + m && a.high.x + m > b.low.x && a.low.y < b.high.y + m && a.high.y + m > b.low.y && drc::safe_distance(a, b, drc::gap(a, b)) + 1e-5 < m;
	}
	bool on_board(const Shape &s) const {
		auto line = s.via ? Line{ s.location, s.location } : s.edges.front();
		double radius = s.via ? s.outerRadius : s.radius;
		if (!mechanical::inside({ Nm(line.a.x), Nm(line.a.y) }, outline)) {
			return false;
		}
		auto prev = outline.back().p;
		for (auto &c : outline) {
			Point p{ double(c.p.first), double(c.p.second) };
			if (line.distance(Line{ { double(prev.first), double(prev.second) }, p }) < radius + minimum || line.distance(p) < c.r + radius + minimum) {
				return false;
			}
			prev = c.p;
		}
		return true;
	}
	bool anchored(const Shape &s) const {
		auto [a, b] = s.edges.front();
		for (auto &t : scene) {
			if (t.id == s.id || t.net != s.net || !(t.layers & s.layers)) {
				continue;
			}
			if (drc::gap(s, t).distance == 0 && !t.touches(a, s.radius) && !t.touches(b, s.radius)) {
				return true;
			}
		}
		return false;
	}
	Path route(Shape s) const {
		if (s.via) {
			if (!on_board(s) || std::any_of(scene.begin(), scene.end(), [&](auto &t) { return blocks(s, t); })) {
				return {};
			}
			return { s.location, s.location };
		}
		auto [a, b] = s.edges.front();
		Point lo{ INFINITY, INFINITY }, hi{ -INFINITY, -INFINITY };
		for (auto &t : scene) {
			if (blocks(s, t)) {
				double pad = std::ceil(margin(s, t) + s.radius) + 1000;
				lo = { std::min(lo.x, std::floor(t.low.x - pad)), std::min(lo.y, std::floor(t.low.y - pad)) };
				hi = { std::max(hi.x, std::ceil(t.high.x + pad)), std::max(hi.y, std::ceil(t.high.y + pad)) };
			}
		}
		if (lo.x > hi.x && on_board(s)) {
			return { a, b };
		}
		if (s.via) {
			return {};
		}
		Path best;
		double length = INFINITY;
		auto test = [&](Path path) {
			path.erase(std::unique(path.begin(), path.end()), path.end());
			double cost = 0;
			for (size_t i = 1; i < path.size(); ++i) {
				s.edges[0] = { path[i - 1], path[i] };
				s.bounds();
				if (!on_board(s) || std::any_of(scene.begin(), scene.end(), [&](auto &t) { return blocks(s, t); })) {
					return;
				}
				auto v = path[i] - path[i - 1];
				cost += std::hypot(v.x, v.y);
			}
			if (cost < length) {
				length = cost;
				best = path;
			}
		};
		if (a.x != b.x && a.y != b.y) {
			test({ a, { a.x, b.y }, b });
			test({ a, { b.x, a.y }, b });
		}
		if (lo.x <= hi.x) {
			for (auto p : { lo, hi }) {
				// Prefer 45 degree entries where there is enough run.
				auto dx = b.x - a.x, dy = b.y - a.y;
				if (dy == 0 && 2 * std::abs(p.y - a.y) < std::abs(dx)) {
					double d = std::copysign(std::abs(p.y - a.y), dx);
					test({ a, { a.x + d, p.y }, { b.x - d, p.y }, b });
				}
				if (dx == 0 && 2 * std::abs(p.x - a.x) < std::abs(dy)) {
					double d = std::copysign(std::abs(p.x - a.x), dy);
					test({ a, { p.x, a.y + d }, { p.x, b.y - d }, b });
				}
				if (a.x != b.x) {
					test({ a, { a.x, p.y }, { b.x, p.y }, b });
				}
				if (a.y != b.y) {
					test({ a, { p.x, a.y }, { p.x, b.y }, b });
				}
			}
		}
		return best;
	}
};

inline Json resolve(const Board &board, const Json &state, Json data, const Json &ops, string mode, string clearance) {
	require(mode == "avoid" || mode == "shove", "Choose avoid or shove", 2);
	double gap = nm(clearance, true);
	require(gap > 0 && gap <= 2147483647 && ops.size() <= 128, "Use positive clearance and at most 128 route legs", 2);
	require(data.at("zones") == 0 || (data.at("zonesEnabled") == true && data.at("zoneFillRequired") == false), "Refill supported zones before assisted routing");
	std::set<string> sources;
	for (auto &op : ops) {
		require(op.at("op") == "addTrack" || op.at("op") == "addVia", "Assistance accepts new route legs only", 2);
		auto item = board.copper.change(op, state.at("copper")).at("afterCopper");
		require(item.at("net") == ops[0].at("net") && sources.insert(item.at("id")).second, "Use one net and distinct route IDs");
		data[item.at("kind") == "via" ? "vias" : "segments"].push_back(item);
	}
	Router router(data, gap);
	Json out = Json::array();
	auto emit = [&](Json op, const Path &path, bool update) {
		string id = op.at("id");
		for (size_t k = 1; k < path.size(); ++k) {
			op["op"] = update && k == 1 ? "updateTrack" : "addTrack";
			op["id"] = k == 1 ? id : mechanical::sibling(id, 0x10000 + k);
			op["start"] = coord(path[k - 1]);
			op["end"] = coord(path[k]);
			out.push_back(op);
		}
	};
	// Only displace a track when its original contacts survive at the endpoints.
	// Keep the entire requested path fixed while finding the replacement.
	if (mode == "shove") {
		std::vector<Shape> draft;
		for (auto &s : router.scene) {
			if (sources.contains(s.id)) {
				draft.push_back(s);
			}
		}
		auto n = router.scene.size();
		for (size_t i = 0; i < n; ++i) {
			const auto &candidate = router.scene[i];
			if (!candidate.track || candidate.edges.size() != 1 || sources.contains(candidate.id) || !std::any_of(draft.begin(), draft.end(), [&](auto &t) { return router.blocks(candidate, t); })) {
				continue;
			}
			auto s = candidate;
			auto item = std::find_if(data.at("segments").begin(), data.at("segments").end(), [&](auto &v) { return v.at("id") == s.id; });
			if (!item->at("editable").get<bool>() || router.anchored(s)) {
				continue;
			}
			auto path = router.route(s);
			if (path.empty()) {
				continue;
			}
			emit({ { "id", s.id }, { "net", s.net }, { "width", item->at("width").get<string>() + "nm" }, { "layer", item->at("layer") } }, path, true);
			router.scene[i].layers = 0;
			for (size_t j = 1; j < path.size(); ++j) {
				s.edges[0] = { path[j - 1], path[j] };
				s.bounds();
				router.scene.push_back(s);
			}
		}
	}
	for (auto &op : ops) {
		auto it = std::find_if(router.scene.begin(), router.scene.end(), [&](auto &s) { return op.at("id") == s.id; });
		require(it != router.scene.end(), "Missing route geometry");
		auto path = router.route(*it);
		require(!path.empty(), "No clear local route. Move the waypoint or via and try again.");
		if (it->via) {
			out.push_back(op);
		} else {
			emit(op, path, false);
		}
	}
	require(out.size() <= 1000, "Split this route into smaller batches");
	return out;
}
} // namespace pcb::assist
