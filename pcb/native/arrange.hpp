#pragma once
#include "board.hpp"

#include <cmath>
#include <numbers>
#include <tuple>

namespace pcb {
inline Nm component(const Json &pair, int axis) {
	return nm(pair.at(axis).get<string>() + "nm");
}

// Conservative bounds of shared pad profiles (size rectangles for old data).
// Pad angles are absolute; pad centers are footprint-local.
struct PadBox {
	Nm left, top, right, bottom;
	bool overlaps(const PadBox &other) const {
		return left < other.right && other.left < right && top < other.bottom && other.top < bottom;
	}
	Nm edge(int axis, bool high) const {
		return axis == 0 ? (high ? right : left) : (high ? bottom : top);
	}
};

inline PadBox pad_box(const Json &fp) {
	const auto &pads = fp.at("pads");
	require(!pads.empty(), "edge alignment requires pads on every footprint");
	auto rotation = [](const Json &item) -> std::pair<double, double> {
		auto a = angle(item.at("angle"));
		switch (a) {
			case 0:
				return { 1, 0 };
			case quarter:
				return { 0, 1 };
			case 2 * quarter:
				return { -1, 0 };
			case 3 * quarter:
				return { 0, -1 };
			default:
				auto theta = a * (2 * std::numbers::pi / turn);
				return { std::cos(theta), std::sin(theta) };
		}
	};
	auto [c, s] = rotation(fp);
	constexpr Nm max = std::numeric_limits<Nm>::max();
	PadBox box{ max, max, -max, -max };
	for (const auto &pad : pads) {
		const auto &local = pad.at("local");
		const auto &size = pad.at("size");
		double u = component(local, 0), v = component(local, 1);
		double x = u * c + v * s, y = v * c - u * s;
		auto [a, b] = rotation(pad);
		if (pad.contains("geometryBounds") && !pad.at("geometryBounds").is_null()) {
			auto &bounds = pad.at("geometryBounds");
			for (int i = 0; i < 4; ++i) {
				double u = component(bounds[i & 1], 0), v = component(bounds[(i >> 1) & 1], 1);
				if (pad.value("geometryMirrored", false)) {
					v = -v;
				}
				double xx = x + u * a + v * b, yy = y + v * a - u * b;
				box.left = std::min<Nm>(box.left, std::llround(xx));
				box.right = std::max<Nm>(box.right, std::llround(xx));
				box.top = std::min<Nm>(box.top, std::llround(yy));
				box.bottom = std::max<Nm>(box.bottom, std::llround(yy));
			}
			continue;
		}
		double w = component(size, 0) * 0.5, h = component(size, 1) * 0.5;
		double rx = std::abs(a) * w + std::abs(b) * h, ry = std::abs(b) * w + std::abs(a) * h;
		box.left = std::min<Nm>(box.left, std::llround(x - rx));
		box.right = std::max<Nm>(box.right, std::llround(x + rx));
		box.top = std::min<Nm>(box.top, std::llround(y - ry));
		box.bottom = std::max<Nm>(box.bottom, std::llround(y + ry));
	}
	const auto &p = fp.at("position");
	Nm x = component(p, 0), y = component(p, 1);
	return { box.left + x, box.top + y, box.right + x, box.bottom + y };
}

// A conservative placement hint only. Compare final positions within a layer,
// including stationary neighbours, and bound the report on dense boards.
inline Json placement_warnings(const Board &board, const Json &poses, const Json &changes) {
	Json warnings = Json::array();
	std::map<string, const Json *> moved;
	for (const auto &change : changes) {
		if (change.contains("afterPose") && change.at("op") != "setModel" && change.at("op") != "setValue" && change.at("op") != "moveReference" && change.at("op") != "lock" && change.at("op") != "unlock") {
			moved.emplace(change.at("id").get<string>(), &change.at("afterPose"));
		}
	}
	if (moved.empty()) {
		return warnings;
	}
	struct Item {
		string id, ref, layer;
		PadBox box;
		bool changed;
	};
	std::vector<Item> items;
	for (const auto &source : board.data.at("footprints")) {
		if (!source.at("capabilities").at("render").at("supported").get<bool>() || source.at("pads").empty()) {
			continue;
		}
		string id = source.at("id");
		auto it = moved.find(id);
		bool changed = it != moved.end();
		auto fp = materialize(source, changed ? *it->second : poses.at(id));
		items.push_back({ id, fp.at("ref"), fp.at("layer"), pad_box(fp), changed });
	}
	std::sort(items.begin(), items.end(), [](auto &a, auto &b) { return std::tie(a.box.left, a.id) < std::tie(b.box.left, b.id); });
	for (size_t i = 0; i < items.size(); ++i) {
		for (size_t j = i + 1; j < items.size() && items[j].box.left < items[i].box.right; ++j) {
			const auto &a = items[i].changed ? items[i] : items[j];
			const auto &b = items[i].changed ? items[j] : items[i];
			if (!a.changed || a.layer != b.layer || !a.box.overlaps(b.box)) {
				continue;
			}
			warnings.push_back({ { "kind", "padBoundsOverlap" }, { "id", a.id }, { "ref", a.ref }, { "otherId", b.id }, { "otherRef", b.ref } });
			if (warnings.size() == 100) {
				return warnings;
			}
		}
	}
	return warnings;
}

// Resolve from the unmodified base revision. Feed every member (even fixed
// endpoints) through the same range, support and lock checks as individual moves.
inline Json expand_arrangement(const Json &op, const Board &board, const Json &poses) {
	const string kind = op.at("op");
	if (op.contains("id") && board.group_store.data.contains(op.at("id").get<string>())) {
		string id = op.at("id");
		auto &group = board.group_store.data.at(id);
		require(group.at("supported") == true, "Group " + id + ": " + group.at("reason").get<string>());
		require(kind == "move" || kind == "rotate" || kind == "flip" || kind == "lock" || kind == "unlock", "Unsupported group operation", 2);
		require(group.at("members").size() <= 1000, "Group exceeds transaction limit", 2);
		string anchor = group.at("members").front();
		Json result = Json::array();
		for (string member : group.at("members")) {
			auto item = op;
			item["id"] = member;
			if ((kind == "rotate" || kind == "flip") && !item.contains("pivotId")) {
				item["pivotId"] = anchor;
			}
			if (kind == "move" && op.contains("x")) {
				item.erase("x");
				item.erase("y");
				item["dx"] = std::to_string(nm(op.at("x"), true) - component(poses.at(anchor).at("position"), 0)) + "nm";
				item["dy"] = std::to_string(nm(op.at("y"), true) - component(poses.at(anchor).at("position"), 1)) + "nm";
			}
			result.push_back(item);
		}
		return result;
	}
	if (kind != "align" && kind != "distribute" && kind != "translate") {
		return Json::array({ op });
	}
	const auto &ids = op.at("ids");
	require(ids.is_array() && ids.size() >= 2 && ids.size() <= 1000, "expected 2..1000 footprint IDs", 2);
	struct Part {
		string id;
		Nm x, y;
	};
	std::vector<Part> parts;
	for (const auto &id : ids) {
		string key = id;
		require(poses.contains(key), "unknown footprint UUID");
		const auto &p = poses.at(key).at("position");
		parts.push_back({ key, component(p, 0), component(p, 1) });
	}
	auto pivot = [&]() {
		string id = op.at("pivotId");
		auto it = std::find_if(parts.begin(), parts.end(), [&](const Part &p) { return p.id == id; });
		require(it != parts.end(), "pivotId must be in ids", 2);
		return it;
	};
	Json result = Json::array();
	auto move = [&](const Part &part, Nm dx, Nm dy) {
		result.push_back({ { "op", "move" }, { "id", part.id }, { "dx", std::to_string(dx) + "nm" }, { "dy", std::to_string(dy) + "nm" } });
	};
	if (kind == "translate") {
		bool relative = op.contains("dx");
		require(op.size() == (relative ? 4u : 5u), "translate expects dx,dy or x,y,pivotId", 2);
		Nm dx = nm(op.at(relative ? "dx" : "x"), true);
		Nm dy = nm(op.at(relative ? "dy" : "y"), true);
		if (!relative) {
			const auto anchor = pivot();
			constexpr Nm limit = 2147483647;
			require(dx >= -limit && dx <= limit && dy >= -limit && dy <= limit, "anchor position outside KiCad range");
			dx -= anchor->x;
			dy -= anchor->y;
		}
		for (const auto &part : parts) {
			move(part, dx, dy);
		}
		return result;
	}
	const string direction = op.at("axis");
	require(direction == "x" || direction == "y", "axis must be x or y", 2);
	const int axis = direction == "x" ? 0 : 1;
	auto pos = [axis](const Part &p) { return axis == 0 ? p.x : p.y; };
	auto shift = [&](const Part &part, Nm delta) { move(part, axis == 0 ? delta : 0, axis == 1 ? delta : 0); };
	if (kind == "align") {
		const string edge = op.value("edge", "origin");
		require(op.size() == 4 + size_t(op.contains("edge")) && (edge == "min" || edge == "max" || edge == "origin"), "use min, origin or max with align", 2);
		auto reference = [&](const Part &p) {
			if (edge == "origin") {
				return pos(p);
			}
			return pad_box(materialize(board.original(p.id), poses.at(p.id))).edge(axis, edge == "max");
		};
		Nm target = reference(*pivot());
		for (const auto &part : parts) {
			shift(part, target - reference(part));
		}
		return result;
	}
	// Ties retain selection order. Round each ideal offset independently,
	// so fractional pitches cannot accumulate error or move the last endpoint.
	std::stable_sort(parts.begin(), parts.end(), [&](const Part &a, const Part &b) { return pos(a) < pos(b); });
	if (op.contains("pitch")) {
		require(op.size() == 5, "fixed pitch requires pivotId", 2);
		Nm pitch = nm(op.at("pitch"), true);
		require(pitch > 0 && pitch <= 4294967294LL, "pitch must be positive and within KiCad range", 2);
		auto anchor = pivot();
		for (auto p = parts.begin(); p != parts.end(); ++p) {
			shift(*p, pos(*anchor) + (p - anchor) * pitch - pos(*p));
		}
	} else {
		require(parts.size() >= 3 && op.size() == 3, "automatic distribution needs at least three parts and only axis and ids", 2);
		Nm first = pos(parts.front());
		Nm span = pos(parts.back()) - first;
		Nm intervals = static_cast<Nm>(parts.size()) - 1;
		require(span >= intervals, "not enough span for distinct origins; specify a pitch", 2);
		Nm i = 0;
		for (const auto &part : parts) {
			shift(part, first + (i * span + intervals / 2) / intervals - pos(part));
			++i;
		}
	}
	return result;
}
} // namespace pcb
