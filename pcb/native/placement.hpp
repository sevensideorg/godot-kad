#pragma once

#include "sexpr.hpp"
#include <sstream>

namespace pcb {
// Angles are exact integer microdegrees. The file's +Y axis points down.
using Angle = std::int64_t;
constexpr Angle quarter = 90000000;
constexpr Angle turn = 4 * quarter;

inline Angle norm(Angle a) {
	return ((a % turn) + turn) % turn;
}
inline Angle angle(const string &s) {
	require(!s.empty() && s.size() < 32 && s.find_first_not_of("-0123456789.") == string::npos, "expected decimal degrees", 2);
	return norm(nm(s));
}
inline Angle at_angle(const Expr &at) {
	return at.atoms.size() > 3 ? angle(at.at(3)) : 0;
}
inline string degrees(Angle a) {
	return mm(norm(a));
}
inline string flip_layer(string name) {
	if (name.starts_with("F.")) {
		name[0] = 'B';
	} else if (name.starts_with("B.")) {
		name[0] = 'F';
	}
	return name;
}
inline Json pose(const Json &fp) {
	return { { "position", fp.at("position") }, { "angle", fp.at("angle") }, { "layer", fp.at("layer") }, { "locked", fp.at("locked") } };
}

// Local Y is mirrored before the new footprint orientation is applied.
// In contrast, pad angles in KiCad files are absolute board angles.
struct Transform {
	Angle old_angle, new_angle;
	bool mirror;
	Angle absolute(Angle a) const {
		return norm(new_angle + (mirror ? old_angle - a : a - old_angle));
	}
};

inline Json materialize(const Json &source, const Json &placement) {
	Json fp = source;
	fp.update(placement);
	if (placement.contains("modelPath")) {
		auto &path = placement.at("modelPath");
		if (path == "") {
			fp.erase("models");
		} else if (fp.contains("models")) {
			fp["models"][0]["path"] = path;
		} else {
			fp["models"] = Json::array({ { { "path", path }, { "hidden", false } } });
		}
		fp.erase("modelPath");
	}
	Transform t{ angle(source.at("angle")), angle(fp.at("angle")), source.at("layer") != fp.at("layer") };
	fp["geometryMirrored"] = t.mirror;
	if (fp.contains("reference")) {
		auto &ref = fp["reference"];
		if (t.mirror || t.old_angle != t.new_angle) {
			Angle a = norm(t.absolute(angle(ref.at("angle"))) + (t.mirror ? turn / 2 : 0));
			ref["angle"] = degrees(ref.at("upright") == true ? a % (turn / 2) : a);
		}
		if (t.mirror) {
			auto &y = ref["local"][1];
			y = std::to_string(-nm(y.get<string>() + "nm"));
			ref["layer"] = flip_layer(ref.at("layer"));
		}
		if (placement.contains("referenceLocal")) {
			ref["local"] = placement.at("referenceLocal");
		}
		fp.erase("referenceLocal");
	}
	for (auto &pad : fp["pads"]) {
		pad["geometryMirrored"] = t.mirror;
		pad["angle"] = degrees(t.absolute(angle(pad.at("angle"))));
		if (t.mirror) {
			auto &y = pad["local"][1];
			y = std::to_string(-nm(y.get<string>() + "nm"));
			for (auto &layer : pad["layers"]) {
				layer = flip_layer(layer);
			}
		}
	}
	if (t.mirror && fp.contains("geometryBounds") && !fp.at("geometryBounds").is_null()) {
		auto &b = fp["geometryBounds"];
		auto lo = b[0][1];
		b[0][1] = std::to_string(-nm(b[1][1].get<string>() + "nm"));
		b[1][1] = std::to_string(-nm(lo.get<string>() + "nm"));
	}
	if (fp.contains("texts")) {
		for (auto &text : fp["texts"]) {
			Angle a = norm(t.absolute(angle(text.at("angle"))) + (t.mirror ? turn / 2 : 0));
			text["angle"] = degrees(text.at("upright") == true ? a % (turn / 2) : a);
			if (t.mirror || t.old_angle != t.new_angle) {
				std::istringstream tokens(text.at("justify").get<string>());
				string token, alignment;
				bool mirrored = false;
				static const std::map<string, string> opposite = { { "left", "right" }, { "right", "left" }, { "top", "bottom" }, { "bottom", "top" } };
				bool reverse = text.at("upright") == true && a >= turn / 2;
				bool toggle = t.mirror && flip_layer(text.at("layer")) != text.at("layer").get<string>();
				while (tokens >> token) {
					if (reverse && opposite.contains(token)) {
						token = opposite.at(token);
					}
					if (token == "mirror") {
						mirrored = true;
						if (toggle) {
							continue;
						}
					}
					alignment += token + " ";
				}
				if (toggle && !mirrored) {
					alignment += "mirror ";
				}
				text["justify"] = alignment;
			}
			if (t.mirror) {
				text["local"][1] = std::to_string(-nm(text.at("local")[1].get<string>() + "nm"));
				text["layer"] = flip_layer(text.at("layer"));
			}
		}
	}
	if (fp.contains("capabilities")) {
		for (string op : { "move", "rotate", "flip" }) {
			auto &cap = fp["capabilities"][op];
			cap["available"] = cap.at("supported") == true && fp.at("locked") == false;
			if (fp.at("locked") == true) {
				cap["reason"] = "Locked footprint";
			} else if (cap.at("supported") == true) {
				cap["reason"] = "";
			}
		}
		fp["movable"] = fp.at("capabilities").at("move").at("available");
		fp["rotatable"] = fp.at("capabilities").at("rotate").at("available");
		fp["flippable"] = fp.at("capabilities").at("flip").at("available");
	} else {
		fp["movable"] = fp.at("editable") == true && fp.at("locked") == false;
	}
	return fp;
}

inline Json transform_pose(const Json &op, const Json &before, const Json &poses, const Json &fp) {
	const string kind = op.at("op");
	Json result = before;
	if (kind == "lock" || kind == "unlock") {
		require(op.size() == 2, "lock/unlock requires only op and id", 2);
		require(fp.at("lockable") == true, "cannot change lock on a grouped footprint");
		result["locked"] = kind == "lock";
		return result;
	}
	require(!before.at("locked").get<bool>(), "locked footprint: " + fp.at("ref").get<string>());
	if (fp.contains("capabilities")) {
		string action = kind == "move" ? "move" : kind;
		auto &cap = fp.at("capabilities").at(action);
		require(cap.at("supported") == true, action + " unavailable: " + cap.at("reason").get<string>());
	} else {
		require(fp.at("editable") == true, "unsupported footprint or board with groups/zones");
	}
	constexpr Nm limit = 2147483647;
	auto read = [](const Json &v) { return nm(v.get<string>() + "nm"); };
	auto &pos = before.at("position");
	Nm x = read(pos[0]), y = read(pos[1]);
	Nm px = x, py = y;
	bool pivot = op.contains("pivotId");
	if (pivot) {
		string id = op.at("pivotId");
		require(poses.contains(id), "unknown pivot footprint");
		const auto &p = poses.at(id).at("position");
		px = read(p[0]);
		py = read(p[1]);
	}
	Angle a = angle(before.at("angle"));
	if (kind == "move") {
		bool relative = op.contains("dx");
		require(op.size() == 4 && op.contains(relative ? "dy" : "y") && op.contains(relative ? "dx" : "x"), "use x,y or dx,dy", 2);
		Nm u = nm(op.at(relative ? "dx" : "x"), true), v = nm(op.at(relative ? "dy" : "y"), true);
		require(u >= -2 * limit && u <= 2 * limit && v >= -2 * limit && v <= 2 * limit, "displacement outside KiCad range");
		x = relative ? x + u : u;
		y = relative ? y + v : v;
	} else if (kind == "rotate") {
		require(op.size() == 3 + size_t(pivot) && (op.contains("degrees") || op.contains("angle")), "use degrees for a relative rotation or angle for an absolute rotation", 2);
		const auto delta = op.contains("degrees") ? angle(op.at("degrees")) : norm(angle(op.at("angle")) - a);
		result["angle"] = degrees(a + delta);
		if (pivot) {
			require(delta % quarter == 0 && !op.contains("angle"), "group pivot requires a relative multiple of 90 degrees", 2);
			for (Angle i = 0; i < delta; i += quarter) {
				Nm prev = x;
				x = px + (y - py);
				y = py - (prev - px);
			}
		}
	} else if (kind == "flip") {
		require(op.size() == 2 + size_t(pivot), "flip requires op, id and optional pivotId", 2);
		if (!fp.contains("capabilities")) {
			require(fp.at("flippable") == true, "unsupported flip geometry");
		}
		result["layer"] = flip_layer(before.at("layer"));
		result["angle"] = degrees(turn / 2 - a);
		if (result.contains("referenceLocal")) {
			auto &v = result["referenceLocal"][1];
			v = std::to_string(-read(v));
		}
		x = 2 * px - x;
	} else {
		throw Error(2, "unknown operation");
	}
	require(x >= -limit && x <= limit && y >= -limit && y <= limit, "position outside KiCad range");
	result["position"] = Json::array({ std::to_string(x), std::to_string(y) });
	return result;
}

// Store patches against the original bytes. Applying in descending order keeps
// token locations stable and restores every original byte on a round trip.
struct Patches {
	std::map<size_t, std::pair<size_t, string>, std::greater<>> edits;
	void set(const Token &token, const string &value) {
		if (token.text != value) {
			edits[token.start] = { token.end - token.start, value };
		}
	}
	void insert(size_t pos, const string &s) { edits[pos] = { 0, s }; }
	void erase(const Expr &e) { edits[e.start] = { e.end - e.start, "" }; }
	void set_angle(const Expr &at, Angle a) {
		a = norm(a);
		if (at_angle(at) == a) {
			return;
		}
		if (at.atoms.size() > 3) {
			set(at.atoms[3], degrees(a));
		} else {
			insert(at.atoms[2].end, " " + degrees(a));
		}
	}
	void mirror_xy(const Expr &e) {
		auto y = nm(e.at(2));
		require(y >= -2147483647 && y <= 2147483647, "invalid local coordinate");
		if (y != 0) {
			set(e.atoms[2], mm(-y));
		}
	}
	void layers(const Expr &e) {
		for (const auto &t : e.atoms) {
			auto other = flip_layer(t.text);
			if (other != t.text) {
				set(t, "\"" + other + "\"");
			}
		}
	}
	void text(const Expr &item, const Transform &t) {
		const auto &at = item.get("at");
		// KiCad keeps ordinary fields upright by exchanging justifications.
		Angle a = norm(t.absolute(at_angle(at)) + (t.mirror ? turn / 2 : 0));
		bool upright = item.value("unlocked") != "yes" && item.value("keep_upright") != "no";
		bool reverse = upright && a >= turn / 2;
		set_angle(at, reverse ? a - turn / 2 : a);
		bool toggle = t.mirror && flip_layer(item.value("layer")) != item.value("layer");
		auto effects = item.find("effects");
		if (!effects) {
			require(!toggle, "text without effects cannot be mirrored");
			return;
		}
		auto justify = effects->find("justify");
		if (!justify) {
			if (toggle) {
				insert(effects->end - 1, " (justify mirror)");
			}
			return;
		}
		bool mirrored = false;
		static const std::map<string, string> opposite = { { "left", "right" }, { "right", "left" }, { "top", "bottom" }, { "bottom", "top" } };
		for (const auto &v : justify->atoms) {
			if (reverse && opposite.contains(v.text)) {
				set(v, opposite.at(v.text));
			}
			if (v.text == "mirror") {
				mirrored = true;
				if (toggle) {
					if (justify->atoms.size() == 2) {
						erase(*justify);
					} else {
						set(v, "");
					}
				}
			}
		}
		if (toggle && !mirrored) {
			insert(justify->end - 1, " mirror");
		}
	}
	void mirror_nested(const Expr &e) {
		for (auto &child : e.children) {
			const auto &key = child.at(0);
			if (key == "xy" || key == "start" || key == "mid" || key == "end" || key == "center" || key == "offset") {
				mirror_xy(child);
			} else {
				mirror_nested(child);
			}
		}
	}
	void footprint(const Expr &e, const Json &p) {
		auto &at = e.get("at");
		for (int i = 0; i < 2; ++i) {
			auto n = nm(p.at("position")[i].get<string>() + "nm");
			if (nm(at.at(i + 1)) != n) {
				set(at.atoms[i + 1], mm(n));
			}
		}
		const auto locked = e.find("locked");
		bool was_locked = locked && e.value("locked") != "no";
		if (was_locked != p.at("locked").get<bool>()) {
			if (!locked) {
				insert(e.atoms.at(1).end, " (locked yes)");
			} else if (locked->atoms.size() > 1) {
				set(locked->atoms[1], was_locked ? "no" : "yes");
			} else {
				erase(*locked);
			}
		}
		Transform t{ at_angle(at), angle(p.at("angle")), e.value("layer") != p.at("layer").get<std::string>() };
		if (p.contains("referenceLocal")) {
			for (auto &item : e.children) {
				if (item.at(0) != "property" || item.at(1) != "Reference") {
					continue;
				}
				auto &loc = item.get("at");
				for (int i = 0; i < 2; ++i) {
					set(loc.atoms[i + 1], mm(nm(p.at("referenceLocal")[i].get<string>() + "nm")));
				}
			}
		}
		if (!t.mirror && t.old_angle == t.new_angle) {
			return;
		}
		set_angle(at, t.new_angle);
		if (t.mirror) {
			layers(e.get("layer"));
			if (auto private_layers = e.find("private_layers")) {
				layers(*private_layers);
			}
		}
		for (const auto &item : e.children) {
			const auto &kind = item.at(0);
			if (kind == "pad") {
				set_angle(item.get("at"), t.absolute(at_angle(item.get("at"))));
			} else if ((kind == "property" && item.find("at")) || kind == "fp_text") {
				text(item, t);
			} else if (!kind.starts_with("fp_")) {
				continue;
			}
			if (!t.mirror) {
				continue;
			}
			if (kind == "pad") {
				if (auto primitives = item.find("primitives")) {
					mirror_nested(*primitives);
				}
				if (auto drill = item.find("drill")) {
					mirror_nested(*drill);
				}
			}
			for (auto &part : item.children) {
				auto &key = part.at(0);
				if (key == "layer" || key == "layers") {
					layers(part);
				}
				if (key == "at" || key == "start" || key == "mid" || key == "end" || key == "center") {
					if (!(kind == "property" && item.at(1) == "Reference" && p.contains("referenceLocal"))) {
						mirror_xy(part);
					}
				}
				if (key == "pts") {
					for (auto &pt : part.children) {
						mirror_xy(pt);
					}
				}
			}
		}
	}
	string apply(string bytes) const {
		for (auto &[pos, patch] : edits) {
			bytes.replace(pos, patch.first, patch.second);
		}
		return bytes;
	}
};
} // namespace pcb
