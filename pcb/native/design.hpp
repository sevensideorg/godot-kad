#pragma once
#include "symbols.hpp"

namespace pcb::design {
// Store only data that the board cannot express. References and connections
// are projected from footprints and pads, never copied into this property.
struct Metadata {
	static constexpr auto key = "PCBStudio.Design.v1";
	Json initial = { { "symbols", Json::object() }, { "classes", Json::object() } };
	Expr field;
	static void validate(const Json &data) {
		const auto &symbols = data.at("symbols"), &classes = data.at("classes");
		require(symbols.is_object() && classes.is_object(), "Invalid design metadata");
		for (auto &[key, entries] : data.items()) {
			require((key == "symbols" || key == "classes" || key == "bindings" || key == "sheets" || key == "models" || key == "schematic") && entries.is_object(), "Invalid design collection");
		}
		if (!schematic::project(data).is_null()) {
			schematic::validate(schematic::project(data));
		}
		auto &sheets = records(data, "sheets");
		validate_sheets(sheets);
		for (auto &[name, model] : records(data, "models").items()) {
			validate_model(name, model);
		}
		for (auto &[id, binding] : records(data, "bindings").items()) {
			require(valid_uuid(id), "Invalid symbol UUID");
			validate_binding(data, sheets, binding);
		}
		for (auto &[id, p] : symbols.items()) {
			require(valid_uuid(id) && p.is_array() && p.size() == 2, "Invalid symbol position");
			for (auto &v : p) {
				Copper::length(v.get<string>() + "nm");
			}
		}
		std::set<string> used;
		for (auto &[name, r] : classes.items()) {
			require(!name.empty() && name.size() <= 80 && name.find_first_of("\r\n\t") == string::npos && r.size() == 5 && r.at("nets").is_array(), "Invalid net class");
			for (auto key : { "width", "size", "drill", "clearance" }) {
				Copper::length(r.at(key).get<string>() + "nm", true);
			}
			require(std::stoll(r.at("size").get<string>()) > std::stoll(r.at("drill").get<string>()), "Via diameter must exceed drill");
			for (string net : r.at("nets")) {
				require(!net.empty() && used.insert(net).second, "Net already assigned to a class: " + net);
			}
		}
	}
	void read(const Expr &root) {
		for (auto &e : root.children) {
			if (e.at(0) != "property" || e.at(1) != key) {
				continue;
			}
			require(field.atoms.empty() && e.atoms.size() == 3, "Duplicate or invalid PCB Studio design property");
			field = e;
			initial = Json::parse(e.at(2));
			validate(initial);
		}
	}
	void render(Patches &p, const Json &data, size_t insertion) const {
		if (data == initial) {
			return;
		}
		auto text = zones::quote(data.dump());
		if (!field.atoms.empty()) {
			p.set(field.atoms[2], text);
		} else {
			p.edits[insertion].second += "\n  (property " + zones::quote(key) + " " + text + ")\n";
		}
	}
};

inline Json edit_class(const Json &before, const Json &op, const std::map<string, string> &names) {
	auto after = before;
	string name = op.at("id");
	if (op.at("op") == "deleteNetClass") {
		require(op.size() == 2 && after.erase(name) == 1, "Unknown net class");
	} else {
		require(op.size() == 7 && op.at("nets").is_array(), "Specify class, nets, width, clearance, size and drill", 2);
		Json rule = { { "nets", op.at("nets") } };
		for (string net : rule.at("nets")) {
			require(std::any_of(names.begin(), names.end(), [&](auto &pair) { return pair.second == net; }), "Unknown net: " + net);
		}
		for (auto k : { "width", "size", "drill", "clearance" }) {
			rule[k] = Copper::length(op.at(k), true);
		}
		after[name] = rule;
	}
	Metadata::validate({ { "symbols", Json::object() }, { "classes", after } });
	return after;
}

inline Json by_net(const Json &data) {
	Json result = Json::object();
	std::map<string, string> ids;
	for (auto &n : data.at("nets")) {
		ids[n.at("name")] = n.at("id");
	}
	for (auto &[name, rule] : data.at("design").at("classes").items()) {
		for (string net : rule.at("nets")) {
			if (!ids.contains(net)) {
				continue;
			}
			auto &r = result[ids.at(net)];
			r = rule;
			r.erase("nets");
			r["name"] = name;
		}
	}
	return result;
}

// Resolve all renames against the same pre-edit names, including swaps.
inline void follow_nets(Json &changes, const Json &classes) {
	if (changes.empty() || classes.empty()) {
		return;
	}
	std::map<string, Json> renames;
	for (auto &c : changes) {
		if (c.at("op") == "renameNet" || c.at("op") == "deleteNet") {
			renames[c.at("beforeNet")] = c.at("afterNet");
		}
	}
	if (renames.empty()) {
		return;
	}
	auto next = classes;
	for (auto &r : next) {
		auto &nets = r["nets"];
		for (auto &n : nets) {
			if (renames.contains(n)) {
				n = renames.at(n);
			}
		}
		nets.erase(std::remove(nets.begin(), nets.end(), Json(nullptr)), nets.end());
	}
	if (next != classes) {
		changes.front()["beforeClasses"] = classes;
		changes.front()["afterClasses"] = next;
	}
}
} // namespace pcb::design
