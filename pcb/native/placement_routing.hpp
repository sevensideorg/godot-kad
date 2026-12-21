#pragma once
#include "assist.hpp"

namespace pcb::placement_routing {
using drc::Shape;
using routing::Point;
inline Json coord(Point p) {
	return Json::array({ std::to_string(std::llround(p.x)), std::to_string(std::llround(p.y)) });
}
inline bool changed_pose(const Json &c) {
	if (c.contains("afterFootprint")) {
		return true;
	}
	if (!c.contains("afterPose")) {
		return false;
	}
	for (string key : { "position", "angle", "layer" }) {
		if (c.at("beforePose").at(key) != c.at("afterPose").at(key)) {
			return true;
		}
	}
	return false;
}
struct Contacts {
	std::set<string> pads;
	bool complete = true;
};
inline Contacts contacts(const std::vector<Shape> &scene, const Shape &source, Point point, const std::set<string> &moved) {
	Contacts out;
	Shape probe;
	probe.edges = { { point, point } };
	probe.radius = source.radius;
	probe.layers = source.layers;
	probe.bounds();
	for (auto &pad : scene) {
		if (!moved.contains(pad.footprint) || !pad.conductive || pad.net.empty() || pad.net != source.net || !(pad.layers & source.layers)) {
			continue;
		}
		auto g = drc::gap(probe, pad);
		bool attached = drc::endpoint_contact(source, pad, point);
		if (attached) {
			out.pads.insert(pad.id);
		} else if (pad.error + source.error > 0 && g.distance <= pad.error + source.error) {
			out.complete = false;
		}
	}
	return out;
}
inline Json difference(const std::set<string> &a, const std::set<string> &b) {
	Json out = Json::array();
	for (auto &id : a) {
		if (!b.contains(id)) {
			out.push_back(id);
		}
	}
	return out;
}
inline Json zone_contacts(const std::vector<Shape> &before, const std::vector<Shape> &after, const std::set<string> &moved, bool pending) {
	Json result = Json::array();
	std::vector<const Shape *> zones;
	std::map<string, std::vector<const Shape *>> current;
	for (auto &s : before) {
		if (s.pour) {
			zones.push_back(&s);
		}
	}
	if (zones.empty()) {
		return result;
	}
	for (auto &s : after) {
		if (s.pour || moved.contains(s.footprint)) {
			current[s.id].push_back(&s);
		}
	}
	std::set<std::pair<string, string>> seen;
	for (auto &pad : before) {
		if (!moved.contains(pad.footprint) || !pad.conductive || pad.net.empty()) {
			continue;
		}
		for (auto z : zones) {
			if (z->net != pad.net || !drc::contact(pad, *z, drc::gap(pad, *z)) || !seen.insert({ pad.id, z->id }).second) {
				continue;
			}
			bool remains = false;
			if (!pending) {
				for (auto p : current[pad.id]) {
					for (auto zone : current[z->id]) {
						remains |= drc::contact(*p, *zone, drc::gap(*p, *zone));
					}
				}
			}
			result.push_back({ { "zone", z->id }, { "pad", pad.id }, { "net", pad.net }, { "after", pending ? Json(nullptr) : Json(remains) }, { "verification", pending ? "refill_required" : "checked" } });
		}
	}
	return result;
}

inline Json impact(const Json &before, const Json &after, const Json &changes) {
	std::set<string> moved;
	for (auto &c : changes) {
		if (changed_pose(c)) {
			moved.insert(c.at("id"));
		}
	}
	Json out = { { "kind", "direct copper endpoint contacts" }, { "complete", true }, { "movedFootprints", moved }, { "endpoints", Json::array() }, { "affectedNets", Json::array() }, { "lost", 0 }, { "gained", 0 }, { "retained", 0 }, { "zoneRefillRequired", after.value("zoneFillRequired", false) } };
	if (moved.empty()) {
		return out;
	}
	std::set<string> nets;
	for (auto data : { &before, &after }) {
		for (auto &fp : data->at("footprints")) {
			if (moved.contains(fp.at("id"))) {
				for (auto &pad : fp.at("pads")) {
					string net = pad.at("net");
					if (pad.at("kind") != "np_thru_hole" && !net.empty() && net != "0") {
						nets.insert(net);
					}
				}
			}
		}
	}
	bool has_routes = !before.at("segments").empty() || !before.at("vias").empty() || !before.at("preview3D").at("arcs").empty();
	if (!has_routes && nets.empty()) {
		return out;
	}
	try {
		auto a = drc::shapes(before, true), b = drc::shapes(after, true);
		for (auto scene : { &a, &b }) {
			std::map<string, size_t> regions;
			for (auto &shape : *scene) {
				if (moved.contains(shape.footprint) && shape.conductive && !shape.net.empty() && ++regions[shape.id] > 1) {
					out["complete"] = false;
					out["reason"] = "Multiple copper islands on " + shape.id + "; reconnect explicitly";
				}
			}
		}
		std::map<string, const Shape *> current;
		for (auto &s : b) {
			if (s.track || s.via) {
				current[s.id] = &s;
			}
		}
		std::set<string> identities;
		for (auto &s : a) {
			if (s.track || s.via) {
				require(valid_uuid(s.id) && identities.insert(s.id).second, "Endpoint impact requires unique copper UUIDs");
			}
		}
		for (auto &source : a) {
			if (source.track || source.via) {
				if (!current.contains(source.id)) {
					continue;
				}
				auto &dest = *current.at(source.id);
				for (int end = 0; end < (source.via ? 1 : 2); ++end) {
					Point p = source.via ? source.location : (end ? source.finish : source.start), q = dest.via ? dest.location : (end ? dest.finish : dest.start);
					auto old = contacts(a, source, p, moved), next = contacts(b, dest, q, moved);
					if (old.pads.empty() && next.pads.empty() && old.complete && next.complete) {
						continue;
					}
					out["complete"] = out.at("complete") == true && old.complete && next.complete;
					Json kept = Json::array();
					for (auto &id : old.pads) {
						if (next.pads.contains(id)) {
							kept.push_back(id);
						}
					}
					auto lost = difference(old.pads, next.pads), gained = difference(next.pads, old.pads);
					out["lost"] = out.at("lost").get<size_t>() + lost.size();
					out["gained"] = out.at("gained").get<size_t>() + gained.size();
					out["retained"] = out.at("retained").get<size_t>() + kept.size();
					nets.insert(source.net);
					out["endpoints"].push_back({ { "id", source.id }, { "kind", source.via ? "via" : source.edges.size() > 1 ? "arc"
																															 : "track" },
							{ "end", end ? "end" : "start" }, { "net", source.net }, { "position", coord(p) }, { "afterPosition", coord(q) }, { "beforePads", old.pads }, { "afterPads", next.pads }, { "lost", lost }, { "gained", gained }, { "retained", kept }, { "complete", old.complete && next.complete } });
				}
			}
		}
		out["zoneContacts"] = zone_contacts(a, b, moved, after.value("zoneFillRequired", false));
		for (auto &link : out.at("zoneContacts")) {
			nets.insert(link.at("net"));
		}
		out["affectedNets"] = nets;
		Json net_result = { { "complete", !before.value("zoneFillRequired", false) && !after.value("zoneFillRequired", false) }, { "nets", Json::array() } };
		size_t work = 0;
		for (auto &net : nets) {
			auto islands = [&](const std::vector<Shape> &scene) {
				std::vector<size_t> selected;
				for (size_t i = 0; i < scene.size(); ++i) {
					if (scene[i].net == net && scene[i].conductive) {
						selected.push_back(i);
					}
				}
				auto result = drc::components(scene, std::move(selected), work);
				if (!result.complete) {
					net_result["complete"] = false;
				}
				return result.count;
			};
			auto old = islands(a), next = islands(b);
			net_result["nets"].push_back({ { "net", net }, { "beforeIslands", old }, { "afterIslands", next } });
		}
		out["netAnalysis"] = net_result;
	} catch (const Error &e) {
		out["complete"] = false;
		out["reason"] = e.what();
	}
	return out;
}

// Preserve all existing copper, including branches and locked tracks. Add only
// the short reconnecting legs, and let the existing router validate obstacles.
inline Json repair(const Board &board, const Json &state, Json data, const Json &impact, double clearance) {
	require(impact.at("complete") == true, "Cannot repair unverified endpoint contacts");
	require(impact.at("endpoints").size() <= 128, "At most 128 endpoint repairs per placement");
	assist::Router router(data, clearance);
	Json changes = Json::array();
	std::set<string> used, connections;
	for (auto &row : impact.at("endpoints")) {
		if (row.at("lost").empty()) {
			continue;
		}
		require(row.at("lost").size() == 1, "Ambiguous pad contact; reconnect explicitly");
		string pad = row.at("lost")[0], track = row.at("id"), net = row.at("net");
		require(valid_uuid(track) && !pad.empty(), "Repair needs stable track and pad identities");
		Point fixed = routing::read(row.at("afterPosition")), target{};
		double best = INFINITY;
		const Shape *matched = nullptr;
		for (auto &s : router.scene) {
			if (s.id == pad && s.net == net && !s.footprint.empty()) {
				const auto *inner = s.error > 0 ? s.inner.get() : &s;
				if (!inner) {
					continue;
				}
				Shape point;
				point.edges = { { fixed, fixed } };
				point.bounds();
				auto g = drc::gap(point, *inner);
				if (g.distance < best) {
					best = g.distance;
					target = g.b;
					matched = &s;
				}
			}
		}
		require(matched, "Changed footprint has no verified target copper for " + pad);
		target = { std::round(target.x), std::round(target.y) };
		string key = net + coord(fixed).dump() + coord(target).dump();
		if (!connections.insert(key).second) {
			continue;
		}
		const Json *source = nullptr;
		for (auto &item : data.at("segments")) {
			if (item.at("id") == track) {
				source = &item;
			}
		}
		for (auto &item : data.at("preview3D").at("arcs")) {
			if (item.at("id") == track) {
				source = &item;
			}
		}
		string layer, width;
		if (source) {
			layer = source->at("layer");
			width = source->at("width").get<string>() + "nm";
		} else {
			require(row.at("kind") == "via", "No source copper for local repair");
			layer = board.copper.layers.at(std::countr_zero(unsigned(matched->layers)));
			width = data.at("netRules").contains(net) ? data.at("netRules").at(net).value("width", "250000") + "nm" : "0.25mm";
		}
		Shape draft;
		draft.track = true;
		draft.net = net;
		draft.layers = stackup::mask(board.copper.layers, layer);
		draft.radius = nm(width, true) / 2.;
		draft.edges = { { target, fixed } };
		draft.bounds();
		auto path = router.route(draft);
		require(path.size() >= 2, "No safe local reconnect path for " + track);
		for (size_t i = 1; i < path.size(); ++i) {
			string id;
			size_t seed = 0xf3000000 + changes.size();
			do {
				id = mechanical::sibling(track, seed++);
			} while (board.copper.uuids.contains(id) || used.contains(id) || state.at("copper").contains(id));
			used.insert(id);
			Json op = { { "op", "addTrack" }, { "id", id }, { "net", net }, { "layer", layer }, { "width", width }, { "start", assist::coord(path[i - 1]) }, { "end", assist::coord(path[i]) } };
			changes.push_back(board.copper.change(op, state.at("copper")));
			auto s = draft;
			s.id = id;
			s.edges = { { path[i - 1], path[i] } };
			s.bounds();
			router.scene.push_back(std::move(s));
		}
	}
	return changes;
}
} // namespace pcb::placement_routing
