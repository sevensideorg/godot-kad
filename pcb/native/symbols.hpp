#pragma once
#include "zones.hpp"

namespace pcb::design {
// A symbol describes electrical intent. Its pin numbers, never pad order,
// select the corresponding terminals on a physical package.
inline const Json &builtins() {
	static const auto models = [] {
		Json result = Json::object();
		auto add = [&](string name, string prefix, std::initializer_list<string> labels) {
			Json pins = Json::object();
			for (const auto &label : labels) {
				pins[std::to_string(pins.size() + 1)] = { { "label", label }, { "type", "passive" } };
			}
			result[name] = { { "prefix", prefix }, { "pins", pins } };
		};
		add("Resistor", "R", { "", "" });
		add("Capacitor", "C", { "", "" });
		add("Diode", "D", { "K", "A" });
		add("LED", "D", { "K", "A" });
		add("Connector 2", "J", { "", "" });
		add("Connector 4", "J", { "", "", "", "" });
		add("Switch", "SW", { "", "" });
		return result;
	}();
	return models;
}

inline bool valid_text(const string &s) {
	return !s.empty() && s.size() <= 128 && std::none_of(s.begin(), s.end(), [](unsigned char c) { return c < 32; });
}

inline void validate_model(const string &name, const Json &model) {
	static const std::set<string> types = { "input", "output", "bidirectional", "tri_state", "passive", "free", "unspecified", "power_in", "power_out", "open_collector", "open_emitter", "no_connect" };
	require(valid_text(name) && !builtins().contains(name) && model.size() == 2 && valid_text(model.at("prefix")), "Invalid or reserved symbol name");
	auto &pins = model.at("pins");
	require(pins.is_object() && !pins.empty() && pins.size() <= 1024, "Expected 1..1024 numbered pins");
	for (auto &[number, pin] : pins.items()) {
		require(valid_text(number) && pin.size() == 2 && types.contains(pin.at("type").get<string>()) && (pin.at("label") == "" || valid_text(pin.at("label"))), "Invalid symbol terminal");
	}
}

inline Json read_library(const string &source) {
	if (source.empty()) {
		return { { "models", builtins() }, { "skipped", 0 } };
	}
	auto root = Parser(source).parse("kicad_symbol_lib");
	Json models = Json::object();
	int skipped = 0;
	for (auto &symbol : root.children) {
		if (symbol.at(0) != "symbol") {
			continue;
		}
		string name = symbol.at(1), prefix = "U";
		Json pins = Json::object();
		bool supported = !symbol.find("extends") && !symbol.find("power");
		for (auto &unit : symbol.children) {
			if (unit.at(0) == "property" && unit.at(1) == "Reference") {
				prefix = unit.at(2);
			}
			if (unit.at(0) != "symbol") {
				continue;
			}
			for (auto &pin : unit.children) {
				if (pin.at(0) != "pin") {
					continue;
				}
				string number = pin.value("number"), label = pin.value("name");
				if (!(unit.at(1).ends_with("_1_1") || unit.at(1).ends_with("_0_1")) || pins.contains(number)) {
					supported = false;
				}
				pins[number] = { { "label", label == "~" ? "" : label }, { "type", pin.at(1) } };
			}
		}
		if (!supported || pins.empty()) {
			++skipped;
			continue;
		}
		Json model = { { "prefix", prefix }, { "pins", std::move(pins) } };
		string key = "KiCad:" + name;
		try {
			validate_model(key, model);
		} catch (const Error &) {
			++skipped;
			continue;
		}
		require(!models.contains(key), "Duplicate symbol " + key);
		models[key] = std::move(model);
	}
	return { { "models", std::move(models) }, { "skipped", skipped } };
}

inline const Json &records(const Json &data, const char *key) {
	static const Json empty = Json::object();
	return data.contains(key) ? data.at(key) : empty;
}
inline const Json &model_for(const Json &data, const string &name) {
	if (builtins().contains(name)) {
		return builtins().at(name);
	}
	require(records(data, "models").contains(name), "Unknown symbol: " + name);
	return data.at("models").at(name);
}
inline void validate_sheets(const Json &sheets) {
	require(sheets.is_object() && sheets.size() <= 256, "Expected at most 256 sheets");
	std::set<std::pair<string, string>> names;
	for (auto &[id, page] : sheets.items()) {
		string name = page.at("name"), parent = page.at("parent");
		require(valid_uuid(id) && page.size() == 2 && valid_text(name) && name.find('/') == string::npos && names.emplace(parent, name).second, "Invalid or duplicate sibling sheet");
		for (int depth = 1; !parent.empty(); ++depth) {
			require(sheets.contains(parent) && depth < 16, "Missing parent, sheet cycle or depth over 16");
			parent = sheets.at(parent).at("parent");
		}
	}
}

inline void validate_binding(const Json &data, const Json &sheets, const Json &binding, const Json *fp = nullptr) {
	string sheet = binding.at("sheet"), model = binding.at("model");
	require(binding.size() == 2 && (sheet.empty() || sheets.contains(sheet)), "Unknown sheet");
	if (model.empty()) {
		return;
	}
	auto &pins = model_for(data, model).at("pins");
	if (!fp) {
		return;
	}
	std::set<string> numbers;
	for (auto &pad : fp->at("pads")) {
		if (pad.at("kind") == "np_thru_hole" || pad.at("number") == "") {
			continue;
		}
		string num = pad.at("number");
		require(pins.contains(num), "No matching symbol pin for pad " + num);
		numbers.insert(num);
	}
	require(numbers.size() == pins.size(), "Symbol and footprint pin numbers must match");
}

// Only store overrides. Removing the last one also restores pre-feature files.
inline void record(Json &change, const string &key, const Json &before, const Json &after) {
	if (before == after) {
		return;
	}
	change["collection"] = key;
	change["beforeRecord"] = before;
	change["afterRecord"] = after;
}
inline void bind(Json &change, const Json &op, const Json &data, const Json &sheets, const Json &fp) {
	auto &bindings = records(data, "bindings");
	auto old = bindings.value(change.at("id").get<string>(), Json(nullptr));
	auto value = old;
	if (op.at("op") == "duplicateFootprint") {
		value = bindings.value(op.at("source").get<string>(), Json(nullptr));
	}
	if (op.contains("sheet") || op.contains("model")) {
		if (value.is_null()) {
			value = { { "sheet", "" }, { "model", "" } };
		}
		for (auto k : { "sheet", "model" }) {
			if (op.contains(k)) {
				value[k] = op.at(k);
			}
		}
		validate_binding(data, sheets, value, &fp);
		if (value.at("sheet") == "" && value.at("model") == "") {
			value = nullptr;
		}
	}
	if (op.at("op") == "deleteFootprint") {
		value = nullptr;
	}
	record(change, "bindings", old, value);
}
} // namespace pcb::design
