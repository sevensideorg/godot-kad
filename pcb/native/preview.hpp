#pragma once
#include "sexpr.hpp"

namespace pcb {
// These primitives supplement inspect. Tessellation and approximate package
// heights belong to the viewport, never to saved poses or routing checks.
inline Json preview_geometry(const Expr &root) {
	Json result = { { "edges", Json::array() }, { "arcs", Json::array() }, { "thickness", nullptr }, { "incomplete", false } };
	if (const auto *general = root.find("general"); general && general->find("thickness")) {
		auto thickness = nm(general->value("thickness"));
		if (thickness > 0) {
			result["thickness"] = std::to_string(thickness);
		}
	}
	for (const auto &e : root.children) {
		const auto &type = e.at(0);
		if (type == "footprint") {
			for (const auto &item : e.children) {
				if (item.value("layer") == "Edge.Cuts") {
					result["incomplete"] = true;
				}
			}
		}
		if (type == "arc") {
			result["arcs"].push_back({ { "points", Json::array({ xy(e.get("start")), xy(e.get("mid")), xy(e.get("end")) }) },
					{ "width", std::to_string(nm(e.value("width"))) }, { "layer", e.value("layer") }, { "net", e.value("net") } });
		}
		if (e.value("layer") != "Edge.Cuts") {
			continue;
		}
		Json points = Json::array();
		if (type == "gr_rect" || type == "gr_line") {
			points = Json::array({ xy(e.get("start")), xy(e.get("end")) });
		} else if (type == "gr_circle") {
			points = Json::array({ xy(e.get("center")), xy(e.get("end")) });
		} else if (type == "gr_arc") {
			points = Json::array({ xy(e.get("start")), xy(e.get("mid")), xy(e.get("end")) });
		} else if (type == "gr_poly") {
			for (const auto &pt : e.get("pts").children) {
				if (pt.at(0) != "xy") {
					result["incomplete"] = true;
					break;
				}
				points.push_back(xy(pt));
			}
		} else {
			result["incomplete"] = true;
			continue;
		}
		result["edges"].push_back({ { "kind", type }, { "points", points } });
	}
	return result;
}

inline Json drill_size(const Expr &pad) {
	if (const auto *drill = pad.find("drill"); drill && drill->atoms.size() > 1) {
		bool oval = drill->at(1) == "oval";
		if (!oval || drill->atoms.size() >= 4) {
			auto x = std::to_string(nm(drill->at(oval ? 2 : 1)));
			return Json::array({ x, oval ? std::to_string(nm(drill->at(3))) : x });
		}
	}
	return nullptr;
}
} // namespace pcb
