#pragma once
#include "board.hpp"

namespace pcb::design {
// Shared strokes in units of 1.27 mm. The generic box handles unknown packages.
inline Json strokes(const string &model, const Json &pins) {
	if (pins.size() != 2) {
		return Json::array();
	}
	if (model == "Resistor") {
		return Json::array({ { { -6, 0 }, { -4, 0 }, { -4, -1 }, { 4, -1 }, { 4, 1 }, { -4, 1 }, { -4, 0 } }, { { 4, 0 }, { 6, 0 } } });
	}
	if (model == "Switch") {
		return Json::array({ { { -6, 0 }, { -3, 0 }, { 3, -2 } }, { { 3, 0 }, { 6, 0 } } });
	}
	if (model == "Capacitor") {
		return Json::array({ { { -6, 0 }, { -1, 0 } }, { { -1, -2 }, { -1, 2 } }, { { 1, -2 }, { 1, 2 } }, { { 1, 0 }, { 6, 0 } } });
	}
	if ((model == "Diode" || model == "LED") && pins[0].at("number") == "2" && pins[1].at("number") == "1") {
		Json result = Json::array({ { { -6, 0 }, { -2, 0 }, { -2, -2 }, { 2, 0 }, { -2, 2 }, { -2, 0 } }, { { 2, -2 }, { 2, 2 } }, { { 2, 0 }, { 6, 0 } } });
		if (model == "LED") {
			for (int x : { 0, 2 }) {
				result.push_back(Json::array({ { x, -2 }, { x + 1, -3 }, { x, -3 } }));
			}
		}
		return result;
	}
	return Json::array();
}
inline Nm geometry(Json &symbol, Json pins, const string &shape) {
	if ((shape == "Diode" || shape == "LED") && pins.size() == 2 && pins[0].at("number") == "1" && pins[1].at("number") == "2") {
		std::swap(pins[0], pins[1]);
	}
	symbol["strokes"] = strokes(shape, pins);
	Nm rows = (pins.size() + 1) / 2;
	Nm half = std::max<Nm>(5080000, (rows + 1) * 1270000);
	symbol["halfHeight"] = std::to_string(half);
	for (size_t i = 0; i < pins.size(); ++i) {
		auto j = Nm(i);
		bool left = j < rows;
		pins[i]["offset"] = { left ? "-12700000" : "12700000", std::to_string((2 * (j % rows) - rows + 1) * 1270000) };
	}
	symbol["pins"] = std::move(pins);
	return half;
}

inline Json catalog(const Json &design) {
	Json result = Json::object();
	auto append = [&](const Json &models) {
		for (auto &[name, model] : models.items()) {
			auto &item = result[name];
			item["prefix"] = model.at("prefix");
			Json pins = Json::array();
			for (auto &[number, pin] : model.at("pins").items()) {
				pins.push_back(pin);
				pins.back()["number"] = number;
			}
			geometry(item, std::move(pins), name);
		}
	};
	append(builtins());
	append(records(design, "models"));
	return result;
}

inline string infer_model(const string &ref, const string &package) {
	if (ref.starts_with("R") && !ref.starts_with("RV")) {
		return "Resistor";
	}
	if (ref.starts_with("C")) {
		return "Capacitor";
	}
	if (ref.starts_with("D") || ref.starts_with("LED")) {
		return package.find("LED") != string::npos ? "LED" : "Diode";
	}
	return "";
}
// Coordinates are nm. Pin offsets use a 100 mil pitch.
inline Json circuit(const Json &data) {
	Json symbols = Json::array(), issues = Json::array();
	auto &design = data.at("design");
	auto &positions = design.at("symbols");
	auto &bindings = records(design, "bindings");
	std::map<string, string> names;
	for (auto &n : data.at("nets")) {
		names[n.at("id")] = n.at("name");
	}
	std::map<string, std::vector<Json>> nodes;
	std::set<string> refs;
	auto issue = [&](const Json &node, string message) {
		issues.push_back({ { "id", node.at("id") }, { "ref", node.at("ref") }, { "pin", node.value("pin", "") }, { "message", message } });
	};
	struct Layout {
		Nm y = 25400000, row = 0, count = 0;
	};
	std::map<string, Layout> layout;
	for (auto &fp : data.at("footprints")) {
		string id = fp.at("id"), ref = fp.at("ref");
		auto binding = bindings.value(id, Json::object());
		string model = binding.value("model", ""), sheet = binding.value("sheet", "");
		const Json *terminals = model.empty() ? nullptr : &model_for(design, model).at("pins");
		Json pins = Json::array();
		Json symbol = { { "model", model }, { "sheet", sheet }, { "id", id }, { "ref", ref }, { "value", fp.at("value") }, { "package", fp.at("package") }, { "dnp", fp.at("dnp") }, { "inBom", fp.at("inBom") } };
		if (!refs.insert(ref).second || ref == "?") {
			issue(symbol, "Duplicate or missing reference");
		}
		std::map<string, size_t> numbers;
		for (auto &pad : fp.at("pads")) {
			string num = pad.at("number"), net = pad.at("net");
			if (num.empty() || pad.at("kind") == "np_thru_hole") {
				continue;
			}
			if (net == "0") {
				net = "";
			}
			if (numbers.contains(num)) {
				auto &pin = pins[numbers.at(num)];
				pin["pads"].push_back(pad.at("id"));
				pin["editable"] = pin.at("editable") == true && pad.at("netEditable") == true;
				if (pin.at("net") != net) {
					issue(symbol, "Conflicting nets on pin " + num);
				}
				continue;
			}
			numbers[num] = pins.size();
			string type = pad.at("pinType"), label;
			if (terminals && terminals->contains(num)) {
				type = terminals->at(num).at("type");
				label = terminals->at(num).at("label");
			}
			Json node = { { "id", id }, { "ref", ref }, { "pin", num }, { "type", type } };
			if (net.empty()) {
				if (type != "no_connect") {
					issue(node, "Unassigned pin");
				}
			} else {
				if (type == "no_connect") {
					issue(node, "No-connect pin is wired");
				}
				nodes[net].push_back(node);
			}
			pins.push_back({ { "number", num }, { "label", label }, { "net", net }, { "name", net.empty() ? "" : names[net] }, { "type", type }, { "pads", Json::array({ pad.at("id") }) }, { "editable", pad.at("netEditable") } });
		}
		if (terminals && (terminals->size() != numbers.size() || std::any_of(numbers.begin(), numbers.end(), [&](auto &entry) { return !terminals->contains(entry.first); }))) {
			issue(symbol, "Symbol and footprint pin numbers differ");
		}
		string shape = model.empty() ? infer_model(ref, fp.at("package")) : model;
		Nm half = geometry(symbol, std::move(pins), shape);
		auto &[y, row, count] = layout[sheet];
		Nm col = count++ % 4;
		if (!col) {
			y += row;
			row = 0;
		}
		row = std::max(row, 2 * half + 17780000);
		symbol["position"] = positions.contains(id) ? positions.at(id) : Json::array({ std::to_string(38100000 + col * 63500000), std::to_string(y + half) });
		symbols.push_back(std::move(symbol));
	}
	for (auto &[net, list] : nodes) {
		if (list.size() == 1) {
			issue(list.front(), "Only one pin on " + names[net]);
		}
		bool driven = std::any_of(list.begin(), list.end(), [](auto &n) { return n.at("type") == "power_out"; });
		bool output = false;
		for (auto &n : list) {
			if (!driven && n.at("type") == "power_in") {
				issue(n, "No power output on " + names[net]);
			}
			if (n.at("type") != "output" && n.at("type") != "power_out") {
				continue;
			}
			if (output) {
				issue(n, "Multiple outputs on " + names[net]);
			}
			output = true;
		}
	}
	return { { "sheets", records(design, "sheets") }, { "symbols", std::move(symbols) }, { "findings", std::move(issues) } };
}
} // namespace pcb::design
