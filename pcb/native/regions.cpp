#include "regions.hpp"

#include <clipper2/clipper.h>

namespace pcb::regions {
namespace c = Clipper2Lib;
static c::Path64 path(const Json &element) {
	c::Path64 result;
	for (auto &p : element.at("points")) {
		result.emplace_back(nm(p[0].get<string>() + "nm"), nm(p[1].get<string>() + "nm"));
	}
	return result;
}
static c::Path64 positive(c::Path64 p) {
	if (!c::IsPositive(p)) {
		std::reverse(p.begin(), p.end());
	}
	return p;
}
static Loop loop(const c::Path64 &path) {
	Loop result;
	for (auto p : path) {
		result.push_back({ double(p.x), double(p.y) });
	}
	return result;
}
static c::Paths64 combine(c::ClipType op, const c::Paths64 &subject, const c::Paths64 &clip = {}) {
	c::Clipper64 engine;
	engine.AddSubject(subject);
	engine.AddClip(clip);
	c::Paths64 result;
	require(engine.Execute(op, c::FillRule::NonZero, result), "Copper polygon operation failed");
	return result;
}
Islands profile(const Json &source) {
	require(source.value("complete", true), "Incomplete copper profile");
	c::Paths64 copper, holes;
	size_t vertices = 0;
	for (auto &e : source.contains("copper") ? source.at("copper") : source.at("elements")) {
		auto p = path(e);
		vertices += p.size();
		require(vertices <= 200000, "Copper profile exceeds polygon budget");
		if (e.at("filled") == true && p.size() >= 3) {
			copper.push_back(positive(p));
		}
		double width = nm(e.at("width").get<string>() + "nm");
		if (width > 0 && p.size() >= 2) {
			auto stroke = c::InflatePaths({ p }, width / 2, c::JoinType::Round,
					e.at("closed") == true ? c::EndType::Joined : c::EndType::Round, 2, 125);
			for (auto &part : stroke) {
				copper.push_back(std::move(part));
			}
		}
	}
	for (auto &e : source.value("holes", Json::array())) {
		holes.push_back(positive(path(e)));
	}
	auto united = combine(c::ClipType::Union, copper);
	c::Clipper64 engine;
	engine.AddSubject(united);
	engine.AddClip(holes);
	c::PolyTree64 tree;
	require(engine.Execute(c::ClipType::Difference, c::FillRule::NonZero, tree), "Copper drill subtraction failed");
	Islands result;
	auto visit = [&](auto &&self, const c::PolyPath64 &node) -> void {
		for (auto &outer : node) {
			Loops island{ loop(outer->Polygon()) };
			for (auto &hole : *outer) {
				island.push_back(loop(hole->Polygon()));
				self(self, *hole);
			}
			if (island[0].size() >= 3) {
				result.push_back(std::move(island));
			}
		}
	};
	visit(visit, tree);
	if (source.contains("copper") && !source.at("copper").empty()) {
		require(!result.empty(), "Pad copper is empty after drill subtraction; use KiCad DRC");
	}
	return result;
}
Loops inset(const Loops &loops, double distance) {
	c::Paths64 paths;
	for (auto &loop : loops) {
		c::Path64 path;
		for (auto p : loop) {
			path.emplace_back(std::llround(p.x), std::llround(p.y));
		}
		if ((paths.empty() && !c::IsPositive(path)) || (!paths.empty() && c::IsPositive(path))) {
			std::reverse(path.begin(), path.end());
		}
		paths.push_back(std::move(path));
	}
	auto paths_in = c::InflatePaths(paths, -distance, c::JoinType::Miter, c::EndType::Polygon);
	Loops result;
	for (auto &p : paths_in) {
		result.push_back(loop(p));
	}
	return result;
}
} // namespace pcb::regions
