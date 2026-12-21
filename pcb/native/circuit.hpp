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

inline void model_geometry(Json &symbol, const Json &model, int unit) {
	auto geometry = schematic::geometry(model, unit);
	Json selected = Json::array();
	for (auto pin : geometry.at("pins")) {
		for (auto &base : symbol.at("pins")) {
			if (pin.at("number") == base.at("number")) {
				auto offset = pin.value("offset", base.at("offset"));
				auto n = base;
				for (auto key : { "type", "label", "length", "angle" }) {
					if (pin.contains(key)) {
						n[key] = pin.at(key);
					}
				}
				n["offset"] = schematic::transform_point(offset, symbol);
				if (pin.contains("length")) {
					double a = angle(pin.at("angle")) * std::numbers::pi / 180000000.;
					double len = nm(pin.at("length").get<string>() + "nm");
					Json end = { std::to_string(nm(offset[0].get<string>() + "nm") + std::llround(len * std::cos(a))), std::to_string(nm(offset[1].get<string>() + "nm") - std::llround(len * std::sin(a))) };
					n["tip"] = schematic::transform_point(end, symbol);
				}
				selected.push_back(n);
			}
		}
	}
	symbol["pins"] = selected;
	symbol["drawings"] = geometry.at("drawings");
	for (auto &g : symbol["drawings"]) {
		for (auto &p : g["points"]) {
			p = schematic::transform_point(p, symbol);
		}
		if (g.contains("position")) {
			g["position"] = schematic::transform_point(g.at("position"), symbol);
		}
	}
	symbol["geometryComplete"] = geometry.at("complete");
	symbol["unit"] = unit;
	symbol["strokes"] = Json::array();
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
			item["units"] = schematic::units(model);
			if (model.contains("source")) {
				model_geometry(item, model, 1);
			}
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
	Json symbols = Json::array(), issues = Json::array(), definitions = Json::object();
	auto &design = data.at("design");
	auto &positions = design.at("symbols");
	auto &bindings = records(design, "bindings");
	auto &project = schematic::project(design);
	Json docs = Json::object(), source_pins = Json::object();
	if (!project.is_null()) {
		for (auto &[id, d] : project.at("documents").items()) {
			docs[id] = schematic::read(d.at("source"));
		}
		for (auto &i : project.at("instances")) {
			string fp = i.at("footprint"), doc = i.at("document");
			if (fp.empty()) {
				continue;
			}
			for (auto &s : docs.at(doc).at("symbols")) {
				if (s.at("id") == i.at("symbol")) {
					auto &pins = docs.at(doc).at("models").at(s.at("modelRef").get<string>()).at("pins");
					if (source_pins.contains(fp)) {
						require(source_pins.at(fp) == pins, "Conflicting pin definitions between units");
					} else {
						source_pins[fp] = pins;
					}
				}
			}
		}
	}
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
		const Json *terminals = source_pins.contains(id) ? &source_pins.at(id) : model.empty() ? nullptr
																							   : &model_for(design, model).at("pins");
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
		symbol["footprint"] = id;
		symbol["unit"] = 1;
		if (!model.empty() && model_for(design, model).contains("source")) {
			auto &definition = model_for(design, model);
			definitions[model] = definition;
			for (int u = 1; u <= schematic::units(definition); ++u) {
				auto instance = symbol;
				instance["definitionRef"] = model;
				instance["id"] = u == 1 ? id : mechanical::sibling(id, 0xf4000000 + u);
				instance["position"] = positions.contains(instance.at("id").get<string>()) ? positions.at(instance.at("id").get<string>()) : Json::array({ std::to_string(nm(symbol.at("position")[0].get<string>() + "nm") + (u - 1) * 38100000), symbol.at("position")[1].get<string>() });
				model_geometry(instance, definition, u);
				symbols.push_back(instance);
			}
		} else {
			symbols.push_back(std::move(symbol));
		}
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
	Json sheet_pages = records(design, "sheets"), artwork = Json::object();
	if (!project.is_null()) {
		std::map<string, Json> base;
		for (auto &s : symbols) {
			base[s.at("footprint")] = s;
		}
		Json expanded = Json::array();
		std::set<string> bound;
		for (auto &[id, p] : project.at("pages").items()) {
			if (!id.empty()) {
				sheet_pages[id] = { { "parent", p.at("parent") }, { "name", p.at("name") } };
			}
			artwork[id] = docs.at(p.at("document").get<string>()).at("artwork");
		}
		for (auto &[id, i] : project.at("instances").items()) {
			string physical = i.at("footprint"), document = i.at("document");
			if (!physical.empty() && !base.contains(physical)) {
				continue;
			}
			for (auto source : docs.at(document).at("symbols")) {
				if (source.at("id") == i.at("symbol")) {
					Json s = physical.empty() ? Json{ { "pins", Json::array() }, { "halfHeight", "5080000" }, { "dnp", false }, { "inBom", false }, { "strokes", Json::array() } } : base.at(physical);
					if (physical.empty()) {
						s["ref"] = i.at("ref");
						s["value"] = source.at("value");
						s["package"] = source.at("package");
						auto &terminals = docs.at(document).at("models").at(source.at("modelRef").get<string>()).at("pins");
						Json pins = Json::array();
						for (auto &[number, pin] : terminals.items()) {
							pins.push_back({ { "number", number }, { "type", pin.at("type") }, { "label", pin.at("label") }, { "net", "" }, { "name", "" }, { "pads", Json::array() }, { "editable", false } });
						}
						geometry(s, pins, "");
					}
					s["id"] = id;
					s["footprint"] = physical;
					s["sheet"] = i.at("sheet");
					s["document"] = document;
					s["sourceId"] = i.at("symbol");
					s["position"] = positions.value(id, source.at("position"));
					s["angle"] = source.at("angle");
					s["mirror"] = source.at("mirror");
					string definition = document + "/" + source.at("modelRef").get<string>();
					auto &model = docs.at(document).at("models").at(source.at("modelRef").get<string>());
					definitions[definition] = model;
					s["definitionRef"] = definition;
					model_geometry(s, model, source.at("unit"));
					expanded.push_back(s);
					bound.insert(physical);
				}
			}
		}
		for (auto &s : symbols) {
			if (!bound.contains(s.at("footprint"))) {
				expanded.push_back(s);
			}
		}
		symbols = std::move(expanded);
		auto encoded = schematic::encode(project, symbols);
		for (auto &[id, p] : project.at("pages").items()) {
			string key = p.at("document") == project.at("root") ? "root" : "sheet-" + p.at("document").get<string>() + ".kicad_sch";
			artwork[id] = schematic::read(encoded.at(key)).at("artwork");
		}
	}
	Json scopes = Json::array();
	for (auto &net : data.at("nets")) {
		string name = net.at("name");
		if (name.empty()) {
			continue;
		}
		string kind = "global", scope = "", label = name;
		if (!project.is_null()) {
			auto slash = name.find_last_of('/');
			if (name.starts_with("/") && slash != string::npos) {
				kind = "local";
				scope = name.substr(0, slash + 1);
				label = name.substr(slash + 1);
			} else {
				kind = "implicit";
				for (auto &items : artwork) {
					for (auto &item : items) {
						if (item.at("kind") == "label" && item.value("text", "") == name && kind == "implicit") {
							kind = "local";
						}
						if (item.at("kind") == "global_label" && item.value("text", "") == name) {
							kind = "global";
						}
					}
				}
			}
			for (auto &items : artwork) {
				for (auto &item : items) {
					if (item.at("kind") == "hierarchical_label" && item.value("text", "") == label) {
						kind = "hierarchical";
					}
				}
			}
		}
		scopes.push_back({ { "id", net.at("id") }, { "name", name }, { "kind", kind }, { "sheetPath", scope }, { "label", label } });
	}
	return { { "definitions", definitions }, { "netScopes", scopes }, { "sheets", sheet_pages }, { "symbols", std::move(symbols) }, { "findings", std::move(issues) }, { "artwork", artwork }, { "project", project } };
}
} // namespace pcb::design
