#pragma once
#include "stackup.hpp"

#include <set>

namespace pcb {
inline bool valid_uuid(const string &s) {
	if (s.size() != 36 || s == "00000000-0000-0000-0000-000000000000") {
		return false;
	}
	for (size_t i = 0; i < s.size(); ++i) {
		if (i == 8 || i == 13 || i == 18 || i == 23) {
			if (s[i] != '-') {
				return false;
			}
		} else if (!std::isdigit(static_cast<unsigned char>(s[i])) && (s[i] < 'a' || s[i] > 'f')) {
			return false;
		}
	}
	return true;
}

// Changes are sparse overrides of the original expressions. A null override
// removes an original item. Removing a newly added item cancels the override.
struct Copper {
	std::map<string, Expr> expressions;
	Json originals = Json::object();
	std::map<string, int> uuids;
	std::set<string> nets;
	size_t insertion = 0;
	bool enabled = false;
	std::set<string> grouped;
	Json layers = Json::array();
	bool has_layer(const string &layer) const { return std::find(layers.begin(), layers.end(), layer) != layers.end(); }

	void collect(const Expr &e) {
		if (e.at(0) == "uuid" && e.atoms.size() == 2) {
			string id = e.at(1);
			std::transform(id.begin(), id.end(), id.begin(), [](unsigned char c) { return std::tolower(c); });
			++uuids[id];
		}
		for (auto &c : e.children) {
			if (e.at(0) == "dimension" && c.at(0) == "gr_text" && c.value("uuid") == e.value("uuid")) {
				continue;
			}
			collect(c);
		}
	}
	void init(const Expr &root, Json &data) {
		insertion = root.end - 1;
		data["unsupportedCopper"] = Json::array();
		collect(root);
		for (const auto &l : root.get("layers").children) {
			if (l.at(1).ends_with(".Cu")) {
				layers.push_back(l.at(1));
			}
		}
		bool canonical = stackup::supported(layers.size());
		for (size_t i = 0; i < layers.size(); ++i) {
			canonical &= layers[i] == stackup::name(i, layers.size());
		}
		data["stackup"] = stackup::read(root, layers, canonical);
		enabled = canonical;
		for (const auto &e : root.children) {
			if (e.at(0) == "group" && e.find("members")) {
				for (size_t i = 1; i < e.get("members").atoms.size(); ++i) {
					grouped.insert(e.get("members").at(i));
				}
			}
			if (e.at(0) == "net" && !e.at(2).empty()) {
				const auto &id = e.at(1);
				if (!id.empty() && id[0] != '0' && id.find_first_not_of("0123456789") == string::npos && id.size() <= 9) {
					nets.insert(id);
				}
			}
		}
		data["routingEnabled"] = enabled;
	}
	void read(Expr &e, Json &data) {
		bool via = e.at(0) == "via";
		string id = e.value("uuid");
		bool locked = e.find("locked") && e.value("locked") != "no";
		bool editable = enabled && !grouped.contains(id) && valid_uuid(id) && uuids[id] == 1 && !locked && e.atoms.size() == 1 && e.find("net");
		Json item = { { "kind", e.at(0) }, { "id", id }, { "net", e.value("net") }, { "locked", locked } };
		if (via) {
			item["position"] = xy(e.get("at"));
			item["size"] = std::to_string(nm(e.value("size")));
			item["drill"] = std::to_string(nm(e.value("drill", "0")));
			Json layers = Json::array();
			if (auto l = e.find("layers")) {
				for (size_t i = 1; i < l->atoms.size(); ++i) {
					layers.push_back(l->at(i));
				}
			}
			item["layers"] = layers;
			bool supported = e.find("drill") && e.atoms.size() == 1 && layers.size() == 2 && layers[0] == "F.Cu" && layers[1] == "B.Cu" && !e.find("padstack") && !e.find("zone_layer_connections") && e.value("remove_unused_layers") != "yes";
			if (!supported) {
				data["unsupportedCopper"].push_back({ { "id", id }, { "reason", "Unsupported via stack or span" } });
			}
			editable = editable && supported;
		} else {
			item["start"] = xy(e.get("start"));
			item["end"] = xy(e.get("end"));
			item["width"] = std::to_string(nm(e.value("width")));
			item["layer"] = e.value("layer");
			editable = editable && has_layer(e.value("layer"));
		}
		item["editable"] = editable;
		data[via ? "vias" : "segments"].push_back(item);
		if (valid_uuid(id) && uuids[id] == 1) {
			originals[id] = item;
			expressions.emplace(id, std::move(e));
		}
	}
	Json get(const Json &delta, const string &id) const {
		if (delta.contains(id)) {
			return delta.at(id);
		}
		return originals.contains(id) ? originals.at(id) : Json(nullptr);
	}
	void put(Json &delta, const string &id, const Json &item) const {
		if (originals.contains(id) ? item == originals.at(id) : item.is_null()) {
			delta.erase(id);
		} else {
			delta[id] = item;
		}
	}
	void inspect(Json &data, const Json &delta) const {
		if (delta.empty()) {
			return;
		}
		for (auto key : { "segments", "vias" }) {
			Json result = Json::array();
			for (auto &item : data[key]) {
				const string id = item.at("id");
				if (!delta.contains(id)) {
					result.push_back(std::move(item));
				} else if (!delta.at(id).is_null()) {
					result.push_back(delta.at(id));
				}
			}
			for (const auto &[id, item] : delta.items()) {
				if (!originals.contains(id) && !item.is_null() && (item.at("kind") == "via") == (string(key) == "vias")) {
					result.push_back(item);
				}
			}
			data[key] = std::move(result);
		}
	}
	static string length(const Json &value, bool dimension = false) {
		Nm n = nm(value.get<string>(), true);
		require(n >= -2147483647LL && n <= 2147483647LL && (!dimension || n > 0), "invalid copper dimension or coordinate");
		return std::to_string(n);
	}
	static Json point(const Json &value) {
		require(value.is_array() && value.size() == 2, "point expects two lengths", 2);
		return Json::array({ length(value[0]), length(value[1]) });
	}
	static bool accepts(const string &op) {
		return op == "addTrack" || op == "updateTrack" || op == "deleteTrack" || op == "addVia" || op == "updateVia" || op == "deleteVia";
	}
	Json change(const Json &op, const Json &delta) const {
		require(enabled, "routing requires a supported stack, through vias and simple copper geometry");
		const string name = op.at("op"), id = op.at("id");
		require(valid_uuid(id), "expected lowercase UUID", 2);
		const bool via = name.ends_with("Via"), add = name.starts_with("add"), remove = name.starts_with("delete");
		const string kind = via ? "via" : "segment";
		Json before = get(delta, id);
		Json after = before;
		if (add) {
			require(!uuids.contains(id) && !delta.contains(id), "UUID already used");
			after = { { "id", id }, { "kind", kind }, { "editable", true }, { "locked", false } };
			if (via) {
				after["layers"] = Json::array({ "F.Cu", "B.Cu" });
			}
		} else {
			require(!before.is_null() && before.at("kind") == kind, "unknown copper item or wrong kind");
			require(before.at("editable") == true, "locked or unsupported copper item");
		}
		if (remove) {
			require(op.size() == 2, "delete expects only op and id", 2);
			after = nullptr;
		} else {
			for (const auto &[key, value] : op.items()) {
				if (key == "op" || key == "id") {
					continue;
				}
				if (key == "net") {
					after[key] = value.get<string>();
				} else if (via && key == "position") {
					after[key] = point(value);
				} else if (!via && (key == "start" || key == "end")) {
					after[key] = point(value);
				} else if ((via && (key == "size" || key == "drill")) || (!via && key == "width")) {
					after[key] = length(value, true);
				} else if (!via && key == "layer") {
					after[key] = value.get<string>();
				} else {
					throw Error(2, "unexpected copper field: " + key);
				}
			}
			require(nets.contains(after.at("net").get<string>()), "select a known nonzero board net");
			if (via) {
				require(after.contains("position") && after.contains("size") && after.contains("drill"), "missing via fields", 2);
				auto dim = [&](const string &key) { return nm(after.at(key).get<string>() + "nm"); };
				require(dim("drill") > 0 && dim("size") > dim("drill"), "via diameter must exceed positive drill");
			} else {
				require(has_layer(after.at("layer")), "unsupported track layer");
				require(after.at("start") != after.at("end"), "zero length track");
				require(nm(after.at("width").get<string>() + "nm") > 0, "track width must be positive");
			}
		}
		return { { "op", name }, { "id", id }, { "ref", via ? "Via" : "Track" }, { "beforeCopper", before }, { "afterCopper", after } };
	}
	static string decimal(const Json &n) { return mm(nm(n.get<string>() + "nm")); }
	static string pair(const Json &p) { return decimal(p.at(0)) + " " + decimal(p.at(1)); }
	void render(Patches &patches, const Json &delta) const {
		string added;
		for (const auto &[id, item] : delta.items()) {
			if (item.is_null()) {
				patches.erase(expressions.at(id));
				continue;
			}
			bool via = item.at("kind") == "via";
			const string net = item.at("net");
			if (!originals.contains(id)) {
				if (via) {
					added += "  (via (at " + pair(item.at("position")) + ") (size " + decimal(item.at("size")) + ") (drill " + decimal(item.at("drill")) + ") (layers \"F.Cu\" \"B.Cu\")";
				} else {
					added += "  (segment (start " + pair(item.at("start")) + ") (end " + pair(item.at("end")) + ") (width " + decimal(item.at("width")) + ") (layer \"" + item.at("layer").get<string>() + "\")";
				}
				added += " (net " + net + ") (uuid \"" + id + "\"))\n";
				continue;
			}
			const auto &e = expressions.at(id);
			const auto &old = originals.at(id);
			for (const auto &[k, v] : item.items()) {
				if (old.at(k) == v) {
					continue;
				}
				const auto &field = e.get(k == "position" ? "at" : k);
				if (v.is_array()) {
					for (int i = 0; i < 2; ++i) {
						if (old.at(k)[i] != v[i]) {
							patches.set(field.atoms.at(i + 1), decimal(v[i]));
						}
					}
				} else {
					patches.set(field.atoms.at(1), k == "net" ? net : k == "layer" ? "\"" + v.get<string>() + "\""
																				   : decimal(v));
				}
			}
		}
		if (!added.empty()) {
			patches.insert(insertion, "\n" + added);
		}
	}
};
} // namespace pcb
