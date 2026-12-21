#pragma once
#include "placement.hpp"

namespace pcb::views {
inline bool matches(const Json &item, const string &type, const string &filter) {
	return ((type=="silk" ? item.value("text","")+" "+item.value("kind","")+" " : "")+item.value("ref","")+(type=="pads" ? "."+item.value("number","") : "")+" "+item.value("name","")+" "+item.value("value","")+" "+item.value("package","")+" "+item.value("net","")+" "+item.value("layer","")+" "+item.at("id").get<string>()).find(filter)!=string::npos;
}
inline Json fields(const Json &item, std::initializer_list<const char *> names) {
	Json out = Json::object();
	for (auto name : names) if (item.contains(name)) out[name] = item.at(name);
	return out;
}
inline Json footprint(const Json &item, bool pads = false) {
	auto out = fields(item, { "id", "ref", "value", "package", "position", "angle", "layer", "locked", "capabilities", "movable", "rotatable", "flippable", "lockable", "groups", "geometryIssues", "dnp", "inBom" });
	out["padCount"] = item.at("pads").size();
	if (pads) out["pads"] = item.at("pads");
	return out;
}
inline Json row(const Json &item, const string &type) {
	if (type == "footprints") return footprint(item);
	if (type == "pads") return fields(item, { "id", "ref", "footprint", "number", "local", "position", "angle", "size", "layers", "kind", "net", "name", "netEditable", "pinType", "drillSize" });
	if (type == "symbols") {
		auto out = fields(item, { "id", "ref", "footprint", "model", "value", "package", "position", "sheet", "unit", "geometryComplete", "dnp", "inBom" });
		out["pinCount"] = item.at("pins").size(); return out;
	}
	if (type == "zoneItems") return fields(item, { "id", "layer", "net", "locked", "editable", "filled", "priority", "connection" });
	return item;
}
inline Json page(const Json &items, int total, int offset, int limit) {
	return { { "items", items }, { "total", total }, { "offset", offset }, { "limit", limit }, { "returned", items.size() },
		{ "nextOffset", offset + int(items.size()) < total ? Json(offset + items.size()) : Json(nullptr) } };
}
} // namespace pcb::views
