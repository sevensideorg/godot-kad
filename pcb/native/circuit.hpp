#pragma once
#include "board.hpp"

namespace pcb::design {
// Shared strokes in units of 1.27 mm. The generic box handles unknown packages.
inline Json strokes(const string &ref, const string &package, const Json &pins) {
	if (pins.size() != 2 || ref.empty()) {
		return Json::array();
	}
	if (ref.starts_with("R") && !ref.starts_with("RV")) {
		return Json::array({ { { -6, 0 }, { -4, 0 }, { -4, -1 }, { 4, -1 }, { 4, 1 }, { -4, 1 }, { -4, 0 } }, { { 4, 0 }, { 6, 0 } } });
	}
	if (ref.starts_with("C")) {
		return Json::array({ { { -6, 0 }, { -1, 0 } }, { { -1, -2 }, { -1, 2 } }, { { 1, -2 }, { 1, 2 } }, { { 1, 0 }, { 6, 0 } } });
	}
	if ((ref.starts_with("D") || ref.starts_with("LED")) && pins[0].at("number") == "2" && pins[1].at("number") == "1") {
		Json result = Json::array({ { { -6, 0 }, { -2, 0 }, { -2, -2 }, { 2, 0 }, { -2, 2 }, { -2, 0 } }, { { 2, -2 }, { 2, 2 } }, { { 2, 0 }, { 6, 0 } } });
		if (package.find("LED") != string::npos) {
			for (int x : { 0, 2 }) {
				result.push_back(Json::array({ { x, -2 }, { x + 1, -3 }, { x, -3 } }));
			}
		}
		return result;
	}
	return Json::array();
}
// Coordinates are nm. Pin offsets use a 100 mil pitch on a single sheet.
inline Json circuit(const Json &data) {
	Json symbols = Json::array(), issues = Json::array();
	auto &positions = data.at("design").at("symbols");
	std::map<string, string> names;
	for (auto &n : data.at("nets")) {
		names[n.at("id")] = n.at("name");
	}
	std::map<string, std::vector<Json>> nodes;
	std::set<string> refs;
	auto issue = [&](const Json &node, string message) {
		issues.push_back({ { "id", node.at("id") }, { "ref", node.at("ref") }, { "pin", node.value("pin", "") }, { "message", message } });
	};
	Nm y = 25400000, row = 0;
	for (auto &fp : data.at("footprints")) {
		string id = fp.at("id"), ref = fp.at("ref");
		Json pins = Json::array();
		Json symbol = { { "id", id }, { "ref", ref }, { "value", fp.at("value") }, { "package", fp.at("package") }, { "dnp", fp.at("dnp") }, { "inBom", fp.at("inBom") } };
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
			string type = pad.at("pinType");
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
			pins.push_back({ { "number", num }, { "net", net }, { "name", net.empty() ? "" : names[net] }, { "type", type }, { "pads", Json::array({ pad.at("id") }) }, { "editable", pad.at("netEditable") } });
		}
		if ((ref.starts_with("D") || ref.starts_with("LED")) && pins.size() == 2 && pins[0].at("number") == "1" && pins[1].at("number") == "2") {
			std::swap(pins[0], pins[1]);
		}
		symbol["strokes"] = strokes(ref, fp.at("package"), pins);
		Nm rows = (pins.size() + 1) / 2;
		Nm half = std::max<Nm>(5080000, (rows + 1) * 1270000);
		Nm col = symbols.size() % 4;
		if (!col) {
			y += row;
			row = 0;
		}
		row = std::max(row, 2 * half + 17780000);
		symbol["position"] = positions.contains(id) ? positions.at(id) : Json::array({ std::to_string(38100000 + col * 63500000), std::to_string(y + half) });
		symbol["halfHeight"] = std::to_string(half);
		for (size_t i = 0; i < pins.size(); ++i) {
			auto j = Nm(i);
			bool left = j < rows;
			pins[i]["offset"] = { left ? "-12700000" : "12700000", std::to_string((2 * (j % rows) - rows + 1) * 1270000) };
		}
		symbol["pins"] = std::move(pins);
		symbols.push_back(std::move(symbol));
	}
	for (auto &[net, list] : nodes) {
		if (list.size() == 1) {
			issue(list.front(), "Only one pin on " + names[net]);
		}
		bool output = false;
		for (auto &n : list) {
			if (n.at("type") != "output" && n.at("type") != "power_out") {
				continue;
			}
			if (output) {
				issue(n, "Multiple outputs on " + names[net]);
			}
			output = true;
		}
	}
	return { { "symbols", std::move(symbols) }, { "findings", std::move(issues) } };
}
} // namespace pcb::design
