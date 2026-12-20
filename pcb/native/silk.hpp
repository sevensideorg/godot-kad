#pragma once
#include "mechanical.hpp"

namespace pcb::silk {
inline bool layer(const string &name) {
	return name == "F.SilkS" || name == "B.SilkS";
}
inline Json reference(const Expr &item) {
	auto effects = item.find("effects");
	auto font = effects ? effects->find("font") : nullptr;
	auto size = font ? font->find("size") : nullptr;
	return { { "layer", item.value("layer") }, { "local", xy(item.get("at")) }, { "angle", degrees(at_angle(item.get("at"))) },
		{ "upright", item.value("unlocked") != "yes" && item.value("keep_upright") != "no" },
		{ "visible", !item.find("hide") || item.value("hide") == "no" },
		{ "height", std::to_string(size ? nm(size->at(2)) : 1000000) } };
}

struct Store {
	std::map<string, Expr> originals;
	size_t layer_end = 0;
	std::set<string> available;
	std::map<string, string> reference_sides;
	// KiCad omits disabled layers from Gerbers even when drawings use them.
	Json missing_layers(const Json &items, const Json &placements) const {
		Json names = Json::array();
		for (string name : { "F.SilkS", "B.SilkS", "Dwgs.User" }) {
			if (available.contains(name)) {
				continue;
			}
			bool moved_reference = false;
			for (auto &[id, pose] : placements.items()) {
				if (pose.contains("referenceLocal") && reference_sides.contains(id)) {
					auto side = pose.at("layer") == "F.Cu" ? reference_sides.at(id) : flip_layer(reference_sides.at(id));
					if (side == name) {
						moved_reference = true;
						break;
					}
				}
			}
			if (moved_reference) {
				names.push_back(name);
				continue;
			}
			for (auto &[id, item] : items.items()) {
				if (item.at("layer") == name && (!originals.contains(id) || originals.at(id).value("layer") != name)) {
					names.push_back(name);
					break;
				}
			}
		}
		return names;
	}
	Json gerbers(Json enabled, const Json &items, const Json &placements) const {
		for (string name : missing_layers(items, placements)) {
			if (layer(name)) {
				enabled.push_back(name.substr(0, 2) + "Silkscreen");
			}
		}
		return enabled;
	}

	static bool only(const Expr &e, const std::set<string> &keys) {
		std::set<string> seen;
		for (auto &field : e.children) {
			if (!keys.contains(field.at(0)) || !seen.insert(field.at(0)).second) {
				return false;
			}
		}
		return true;
	}
	void init(const Expr &root, const Copper &copper, Json &data) {
		auto &layers = root.get("layers");
		layer_end = layers.end - 1;
		for (auto &l : layers.children) {
			available.insert(l.at(1));
		}
		data["silk"] = Json::object();
		data["silkEnabled"] = !root.find("group");
		for (auto &e : root.children) {
			auto id = e.value("uuid"), side = e.value("layer");
			if ((!layer(side) && side != "Dwgs.User") || !valid_uuid(id) || !copper.uuids.contains(id) || copper.uuids.at(id) != 1) {
				continue;
			}
			static const std::set<string> kinds = { "gr_line", "gr_rect", "gr_circle", "gr_poly", "gr_text", "dimension" };
			if (!kinds.contains(e.at(0))) {
				continue;
			}
			auto kind = e.at(0) == "dimension" ? "dimension" : e.at(0).substr(3);
			bool locked = e.find("locked") && e.value("locked") != "no";
			bool editable = !locked && data.at("silkEnabled") == true && e.get("layer").atoms.size() == 2;
			Json item = { { "kind", kind }, { "id", id }, { "layer", side }, { "locked", locked } };
			if (kind == "dimension") {
				if (side != "Dwgs.User" || e.value("type") != "aligned" || !e.find("style") || !e.find("height")) {
					continue;
				}
				auto pts = zones::points(e);
				auto &style = e.get("style");
				if (pts.size() != 2 || !style.find("thickness")) {
					continue;
				}
				item["position"] = pts[0];
				item["end"] = pts[1];
				item["offset"] = std::to_string(nm(e.value("height")));
				item["width"] = std::to_string(nm(style.value("thickness")));
				editable = editable && only(e, { "type", "layer", "uuid", "pts", "height", "format", "style" }) && e.find("format") && e.get("format").value("units") == "2" && only(e.get("format"), { "units", "units_format", "precision" }) && only(style, { "thickness", "arrow_length", "text_position_mode", "arrow_direction", "extension_height", "extension_offset", "keep_text_aligned" });
			} else if (kind == "text") {
				auto effects = e.find("effects");
				auto font = effects ? effects->find("font") : nullptr;
				if (!font || !font->find("size") || !font->find("thickness") || !e.find("at")) {
					continue;
				}
				auto justify = effects->find("justify");
				auto &size = font->get("size");
				editable = editable && e.atoms.size() == 2 && only(e, { "at", "layer", "uuid", "locked", "effects" }) &&
						only(*effects, { "font", "justify" }) && only(*font, { "size", "thickness" }) && nm(size.at(1)) == nm(size.at(2)) &&
						(side == "B.SilkS" ? justify && justify->atoms.size() == 2 && justify->at(1) == "mirror" : !justify) &&
						e.at(1).find_first_of("\r\n") == string::npos;
				item["position"] = xy(e.get("at"));
				item["text"] = e.at(1);
				item["angle"] = degrees(at_angle(e.get("at")));
				item["height"] = std::to_string(nm(size.at(2)));
				item["width"] = std::to_string(nm(font->value("thickness")));
			} else {
				auto stroke = e.find("stroke");
				if (!stroke || !stroke->find("width")) {
					continue;
				}
				editable = editable && e.atoms.size() == 1 && only(e, { "layer", "uuid", "locked", "start", "end", "center", "pts", "stroke", "fill" }) &&
						only(*stroke, { "width", "type" }) && (stroke->value("type", "default") == "default" || stroke->value("type") == "solid");
				item["width"] = std::to_string(nm(stroke->value("width")));
				if (kind == "poly") {
					item["points"] = zones::points(e);
					if (item.at("points").size() < 3) {
						continue;
					}
				} else {
					item["position"] = xy(e.get(kind == "circle" ? "center" : "start"));
					item["end"] = xy(e.get("end"));
				}
				if (kind != "line") {
					auto fill = e.value("fill", "no");
					editable = editable && (fill == "yes" || fill == "no" || fill == "solid" || fill == "none");
					item["filled"] = fill == "yes" || fill == "solid";
				}
			}
			item["editable"] = editable;
			data["silk"][id] = std::move(item);
			originals.emplace(id, e);
		}
	}
	static bool accepts(const string &op) {
		return op == "addSilk" || op == "updateSilk" || op == "deleteSilk";
	}
	static Json edit(const Json &op, const Json &state, const Copper &copper) {
		string id = op.at("id"), action = op.at("op");
		bool add = action == "addSilk";
		require(valid_uuid(id), "Expected lowercase UUID", 2);
		const auto &items = state.at("silk");
		if (add) {
			require(!copper.uuids.contains(id) && !items.contains(id) && !state.at("copper").contains(id) && !state.at("pours").contains(id) && !state.at("mechanical").contains(id), "Silk UUID already used");
		} else {
			require(items.contains(id) && items.at(id).at("editable") == true, "Unknown, locked or unsupported silk item");
		}
		Json before = add ? Json(nullptr) : items.at(id);
		Json item = before;
		if (action == "deleteSilk") {
			require(op.size() == 2, "Delete expects only an ID", 2);
			item = nullptr;
		} else {
			require(!add || op.contains("kind"), "Missing silk kind", 2);
			string kind = add ? op.at("kind") : before.at("kind");
			bool text = kind == "text", poly = kind == "poly", can_fill = poly || kind == "rect" || kind == "circle";
			bool dim = kind == "dimension";
			require(dim || text || can_fill || kind == "line", "Unsupported silk kind", 2);
			if (add) {
				item = { { "id", id }, { "kind", kind }, { "editable", true }, { "locked", false } };
				if (text) {
					item["angle"] = "0";
				}
				if (can_fill) {
					item["filled"] = poly;
				}
			}
			for (auto &[key, v] : op.items()) {
				if (key == "op" || key == "id" || (add && key == "kind")) {
					continue;
				}
				if (key == "layer" && (v == "Dwgs.User" || (!dim && layer(v)))) {
					item[key] = v;
				} else if (dim && key == "offset") {
					item[key] = Copper::length(v);
				} else if (key == "width" || (text && key == "height")) {
					item[key] = Copper::length(v, true);
				} else if (!poly && (key == "position" || (!text && key == "end"))) {
					item[key] = Copper::point(v);
				} else if (text && key == "angle") {
					item[key] = degrees(angle(v));
				} else if (text && key == "text" && v.is_string()) {
					item[key] = v;
				} else if (can_fill && key == "filled" && v.is_boolean()) {
					item[key] = v;
				} else if (poly && key == "points" && v.is_array()) {
					item[key] = Json::array();
					for (auto &p : v) {
						item[key].push_back(Copper::point(p));
					}
				} else {
					throw Error(2, "Invalid silk field: " + key);
				}
			}
			require(!dim || item.contains("offset"), "Dimension needs a signed offset", 2);
			require(item.contains("layer") && item.contains("width") && item.contains(poly ? "points" : "position"), "Missing silk geometry, layer or width", 2);
			if (text) {
				auto label = item.value("text", "");
				require(item.contains("height") && label.find_first_not_of(' ') != string::npos && label.size() <= 1024 &&
								std::none_of(label.begin(), label.end(), [](unsigned char c) { return c < 32 || c == 127; }),
						"Expected height and single-line text", 2);
			} else if (poly) {
				zones::validate(item.at("points"));
			} else {
				require(item.contains("end"), "Missing silk end point", 2);
				auto &a = item.at("position"), &b = item.at("end");
				require(a != b && (kind != "rect" || (a[0] != b[0] && a[1] != b[1])), "Degenerate silk shape");
			}
		}
		return { { "op", action }, { "id", id }, { "ref", "Silk " + (item.is_null() ? before : item).at("kind").get<string>() }, { "beforeSilk", before }, { "afterSilk", item } };
	}
	static string encode(const Json &item) {
		string kind = item.at("kind"), side = item.at("layer"), width = Copper::decimal(item.at("width"));
		if (kind == "dimension") {
			return "(dimension (type aligned) (layer \"Dwgs.User\") (uuid " + zones::quote(item.at("id")) + ") (pts (xy " + Copper::pair(item.at("position")) + ") (xy " + Copper::pair(item.at("end")) + ")) (height " + Copper::decimal(item.at("offset")) + ")"
																																																															   " (format (units 2) (units_format 1) (precision 3)) (style (thickness " +
					width + ") (arrow_length 1.27) (text_position_mode 0) (arrow_direction outward) (extension_height 0.58642) (extension_offset 0) (keep_text_aligned yes)))";
		}
		string out = "(gr_" + kind;
		if (kind == "text") {
			string h = Copper::decimal(item.at("height"));
			out += " " + zones::quote(item.at("text")) + " (at " + Copper::pair(item.at("position")) + " " + item.at("angle").get<string>() + ")";
			out += " (effects (font (size " + h + " " + h + ") (thickness " + width + "))" + (side == "B.SilkS" ? " (justify mirror)" : "") + ")";
		} else {
			if (kind == "poly") {
				out += " " + zones::polygon(item.at("points"));
			} else {
				out += string(kind == "circle" ? " (center " : " (start ") + Copper::pair(item.at("position")) + ") (end " + Copper::pair(item.at("end")) + ")";
			}
			out += " (stroke (width " + width + ") (type default))";
			if (kind != "line") {
				out += item.at("filled") == true ? " (fill yes)" : " (fill no)";
			}
		}
		return out + " (layer " + zones::quote(side) + ") (uuid " + zones::quote(item.at("id")) + "))";
	}
	void render(Patches &patches, const Json &initial, const Json &items, const Json &placements, size_t insertion) const {
		for (string name : missing_layers(items, placements)) {
			if (name == "Dwgs.User") {
				patches.edits[layer_end].second += "\n    (17 \"Dwgs.User\" user \"User.Drawings\")";
				continue;
			}
			patches.edits[layer_end].second += "\n    (" + string(name == "F.SilkS" ? "5" : "7") + " " + zones::quote(name) + " user " + zones::quote(name.substr(0, 2) + "Silkscreen") + ")";
		}
		for (auto &[id, e] : originals) {
			if (!items.contains(id)) {
				patches.erase(e);
			} else if (items.at(id) != initial.at(id)) {
				patches.edits[e.start] = { e.end - e.start, encode(items.at(id)) };
			}
		}
		for (auto &[id, item] : items.items()) {
			if (!originals.contains(id)) {
				patches.edits[insertion].second += "\n  " + encode(item) + "\n";
			}
		}
	}
};
} // namespace pcb::silk
