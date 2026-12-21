#pragma once
#include "drc.hpp"

namespace pcb::guides {
using drc::Shape;
using routing::Point;

// A drag is a read-only translation of the selected pads. Preserve the
// revision cache and include fixed tracks even if their layer is hidden.
inline Json ratsnest(std::vector<Shape> all, const Json &req) {
	if (req.contains("moving")) {
		const auto &ids = req.at("moving");
		require(ids.is_array() && ids.size() <= 1000, "Invalid drag selection", 2);
		std::set<string> moving(ids.begin(), ids.end());
		auto delta = routing::read(Copper::point(req.at("delta")));
		for (auto &s : all) {
			if (!s.footprint.empty() && moving.contains(s.footprint)) {
				for (auto &e : s.edges) {
					e.a = e.a + delta;
					e.b = e.b + delta;
				}
				if (s.inner) {
					s.inner = std::make_shared<Shape>(*s.inner);
					for (auto &e : s.inner->edges) {
						e.a = e.a + delta;
						e.b = e.b + delta;
					}
					s.inner->index.clear();
					s.inner->partition(0, s.inner->edges.size());
					s.inner->bounds();
				}
				s.index.clear();
				if (s.polygon || s.pour) {
					s.partition(0, s.edges.size());
				}
				s.bounds();
			}
		}
	}
	std::stable_sort(all.begin(), all.end(), [](auto &a, auto &b) { return a.low.x < b.low.x; });
	std::map<string, std::vector<size_t>> nets;
	size_t pairs = 0;
	for (size_t i = 0; i < all.size(); ++i) {
		if (all[i].net.empty() || !all[i].conductive) {
			continue;
		}
		auto &net = nets[all[i].net];
		pairs += net.size();
		// Bound quadratic work on the shared interactive session.
		require(pairs <= 2000000, "Large net. Use DRC for connectivity.");
		net.push_back(i);
	}
	Json links = Json::array();
	auto endpoint = [](const Shape &s, Point p) {
		return Json{ { "position", s.item(p).at("position") }, { "footprint", s.footprint }, { "layers", s.layers } };
	};
	drc::missing_links(all, nets, [&](const Shape &a, const Shape &b, const drc::Gap &g) {
		require(links.size() < 10000, "Over 10,000 links. Use DRC for connectivity.");
		links.push_back({ { "net", a.net }, { "a", endpoint(a, g.a) }, { "b", endpoint(b, g.b) } });
	});
	return { { "links", links } };
}

// Return the closest violation on each leg of a proposed single-net route.
// No draft geometry participates in committed checks, history or file output.
inline Json clearance(const std::vector<Shape> &all, const Json &req, const Json &rules, const Json &layers) {
	const auto &draft = req.at("draft");
	require(draft.is_array() && !draft.empty() && draft.size() <= 1000, "Expected 1..1000 draft items", 2);
	require(all.size() <= 4000000 / draft.size(), "Large draft. Run DRC after routing.");
	const string net = req.at("net");
	require(!net.empty() && net != "0", "Choose a net", 2);
	auto limit = nm(req.at("clearance"), true);
	require(limit > 0 && limit <= 2147483647, "Invalid minimum gap", 2);
	if (rules.contains(net)) {
		limit = std::max(limit, Nm(routing::dim(rules.at(net), "clearance")));
	}
	Json hits = Json::array();
	for (size_t i = 0; i < draft.size(); ++i) {
		const auto &leg = draft.at(i);
		auto layer = leg.at("layer").get<string>();
		require(layer == "via" || std::find(layers.begin(), layers.end(), layer) != layers.end(), "Unsupported draft layer", 2);
		Shape s;
		s.layers = stackup::mask(layers, layer == "via" ? "*.Cu" : layer);
		s.radius = double(nm(Copper::length(leg.at("width"), true) + "nm")) / 2;
		Point a = routing::read(Copper::point(leg.at("start")));
		s.edges = { { a, layer == "via" ? a : routing::read(Copper::point(leg.at("end"))) } };
		s.bounds();
		double best = std::numeric_limits<double>::infinity();
		Json hit;
		for (const auto &other : all) {
			const double minimum = std::max(double(limit), other.clearance);
			const double bound = std::min(best, minimum);
			if (net == other.net || !(s.layers & other.layers) || other.low.x > s.high.x + bound ||
					other.high.x < s.low.x - bound || other.low.y > s.high.y + bound || other.high.y < s.low.y - bound) {
				continue;
			}
			auto g = drc::gap(s, other);
			if (drc::safe_distance(s, other, g) + 1e-5 < bound) {
				best = g.distance;
				hit = { { "leg", i }, { "item", other.item(g.b) }, { "zone", other.pour },
					{ "position", s.item(g.a).at("position") }, { "required", std::to_string(Nm(minimum)) },
					{ "actual", std::to_string(Nm(std::floor(best + 1e-5))) } };
				if (best == 0) {
					break;
				}
			}
		}
		if (!hit.is_null()) {
			hits.push_back(std::move(hit));
		}
	}
	return { { "hits", hits }, { "minimum", std::to_string(limit) } };
}
} // namespace pcb::guides
