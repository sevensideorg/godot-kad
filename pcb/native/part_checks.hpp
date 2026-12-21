#pragma once
#include "drc.hpp"
#include "parts.hpp"

namespace pcb::parts {
// Assign one temporary net per terminal, then reuse the board copper checker.
// This catches internal shorts and drill collisions without a second geometry engine.
inline Json checked_preview(const Json &req) {
	auto fp = preview(req);
	string text = instantiate(req.at("module"), req.at("package"), "abc12345-0000-4000-8000-000000000000", "U1", nullptr, true);
	auto root = Parser(text).parse("footprint");
	Patches patch;
	std::map<string, string> nets;
	string table = "(net 0 \"\")";
	for (auto &pad : root.children) {
		if (pad.at(0) == "pad" && pad.at(2) != "np_thru_hole") {
			string number = pad.at(1);
			if (!nets.contains(number)) {
				nets[number] = std::to_string(nets.size() + 1);
				table += " (net " + nets[number] + " " + zones::quote("pin-" + number) + ")";
			}
			patch.insert(pad.end - 1, " (net " + nets[number] + " " + zones::quote("pin-" + number) + ")");
		}
	}
	Board board("(kicad_pcb (version 20241229) (layers (0 \"F.Cu\" signal) (2 \"B.Cu\" signal)) " + table + patch.apply(text) + ")");
	auto checked = drc::check(board, 1);
	Json failures = Json::array();
	for (auto &f : checked.at("findings")) {
		if (f.at("type") == "clearance" || f.value("rule", "") == "copper_drill") {
			failures.push_back(f);
		}
	}
	return { { "footprint", fp }, { "copperCheck", { { "available", true }, { "complete", checked.at("coverage").at("complete") }, { "scope", "terminal isolation and drill obstacles at 1 nm; manufacturing rules excluded" }, { "findings", failures } } } };
}
} // namespace pcb::parts
