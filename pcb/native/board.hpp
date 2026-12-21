#pragma once
#include "design.hpp"
#include "geometry.hpp"
#include "groups.hpp"
#include "preview.hpp"
#include "silk.hpp"

#include <set>
namespace pcb {
struct Board {
	string source;
	Json data;
	Copper copper;
	Patches source_patches;
	std::map<string, Expr> net_fields;
	std::set<string> other_nets;
	size_t net_position = 0;
	zones::Store pours;
	mechanical::Store mechanics;
	silk::Store legends;
	design::Metadata metadata;
	std::map<string, Expr> footprints;
	std::map<string, size_t> indices;
	geometry::Profiles geometry_profiles;
	groups::Store group_store;

	explicit Board(string bytes, const Json &stack = nullptr) :
			source(std::move(bytes)) {
		auto root = Parser(source).parse();
		group_store.read(root);
		require(root.value("version") == "20241229", "only KiCad 9 format 20241229 is supported");
		data = { { "units", "nm" }, { "format", "20241229" }, { "footprints", Json::array() },
			{ "segments", Json::array() }, { "vias", Json::array() }, { "outline", Json::array() },
			{ "layers", Json::array() }, { "nets", Json::array() }, { "zones", 0 } };
		data["preview3D"] = preview_geometry(root);
		data["gerberLayers"] = Json::array();
		if (!stack.is_null()) {
			stackup::patch(source_patches, root, stack);
			data["gerberLayers"] = data["layers"] = stack.at("layers");
			data["preview3D"]["thickness"] = std::to_string(stack.at("total").get<Nm>());
		}
		for (const auto &l : root.get("layers").children) {
			if (!stack.is_null() && l.at(1).ends_with(".Cu")) {
				continue;
			}
			data["layers"].push_back(l.at(1));
			// The CLI expects the canonical layer name, independent of user aliases.
			auto layer = l.at(1);
			if (layer == "F.SilkS" || layer == "B.SilkS") {
				layer = layer == "F.SilkS" ? "F.Silkscreen" : "B.Silkscreen";
			}
			if (layer.ends_with(".Cu") || layer == "Edge.Cuts" || layer == "F.Mask" || layer == "B.Mask" ||
					layer == "F.Paste" || layer == "B.Paste" || layer == "F.Silkscreen" || layer == "B.Silkscreen") {
				data["gerberLayers"].push_back(layer);
			}
		}
		Json board_graphics = Json::array();
		data["boardGeometryIssues"] = Json::array();
		for (auto &e : root.children) {
			string kind = e.at(0);
			if (!e.value("layer").ends_with(".Cu") || kind == "footprint" || kind == "segment" || kind == "arc" || kind == "via" || kind == "zone") {
				continue;
			}
			try {
				auto g = geometry::graphic(e);
				g["id"] = e.value("uuid");
				g["layer"] = e.value("layer");
				g["net"] = e.value("net");
				board_graphics.push_back(g);
			} catch (const Error &error) {
				data["boardGeometryIssues"].push_back({ { "id", e.value("uuid") }, { "reason", error.what() } });
			}
		}
		if (!board_graphics.empty()) {
			data["boardGraphicsRef"] = geometry_profiles.add({ { "elements", board_graphics } });
		}
		copper.init(root, data);
		const bool grouped = root.find("group") != nullptr;
		pours.init(root, copper, data);
		// Validate the original zones against their original layers before
		// switching to the live stack. Deleted zones remain undoable.
		if (!stack.is_null()) {
			copper.layers = stack.at("layers");
			data["stackup"] = stack;
			data["stackup"]["editable"] = data["stackup"]["explicit"] = true;
		}
		mechanics.init(root, copper, data);
		legends.init(root, copper, data);
		metadata.read(root);
		data["design"] = metadata.initial;
		const bool zones = root.find("zone") && !pours.enabled;
		data["partsEnabled"] = !grouped && !zones;
		data["netEditingEnabled"] = !grouped && !zones;
		net_position = root.get("layers").end;
		if (zones) {
			copper.enabled = false;
			data["routingEnabled"] = false;
		}
		for (auto &e : root.children) {
			auto kind = e.at(0);
			if (kind == "net") {
				net_position = e.end;
				if (!net_fields.emplace(e.at(1), e).second || (e.at(1) != "0" && !copper.nets.contains(e.at(1)))) {
					data["netEditingEnabled"] = false;
				}
				data["nets"].push_back({ { "id", e.at(1) }, { "name", e.at(2) } });
			}
			if (kind != "via" && kind != "segment" && kind != "zone" && kind != "arc" && e.find("net")) {
				other_nets.insert(e.value("net"));
			}
			if (kind == "zone") {
				data["zones"] = data["zones"].get<int>() + 1;
			}
			if (kind == "footprint") {
				const auto &pos = e.get("at");
				auto id = e.value("uuid");
				if (data.at("mechanical").contains(id) && mechanical::hole_name(e.at(1))) {
					continue;
				}
				require(!id.empty() && !footprints.contains(id), "missing or duplicate footprint UUID");
				auto center = xy(pos);
				indices[id] = data["footprints"].size();
				Json fp = { { "id", id }, { "package", e.at(1) }, { "ref", "?" }, { "value", "" },
					{ "layer", e.value("layer") }, { "position", center },
					{ "angle", degrees(at_angle(pos)) },
					{ "locked", e.find("locked") && e.value("locked") != "no" },
					{ "pads", Json::array() } };
				auto attr = e.find("attr");
				auto flag = [&](const string &name) { return attr && std::any_of(attr->atoms.begin(), attr->atoms.end(), [&](auto &v) { return v.text == name; }); };
				fp["dnp"] = flag("dnp");
				fp["boardOnly"] = flag("board_only");
				fp["inBom"] = !flag("exclude_from_bom") && !fp.at("boardOnly").get<bool>();
				bool simple = (e.value("layer") == "F.Cu" || e.value("layer") == "B.Cu") && !grouped && !zones;
				static const std::set<string> graphics = { "fp_line", "fp_arc", "fp_rect", "fp_circle", "fp_poly", "fp_curve", "fp_text" };
				require(e.atoms.size() == 2, "unsupported footprint flags");
				fp["lockable"] = !group_store.blocked(id);
				fp["groups"] = Json::array();
				if (group_store.owners.contains(id)) {
					for (auto &group : group_store.owners.at(id)) {
						fp["groups"].push_back(group);
					}
				}
				for (const auto &item : e.children) {
					const auto &type = item.at(0);
					if (type == "model") {
						Json model = { { "path", item.at(1) }, { "hidden", item.value("hide") == "yes" } };
						for (auto key : { "offset", "scale", "rotate" }) {
							if (auto field = item.find(key); field && field->find("xyz")) {
								auto &xyz = field->get("xyz");
								model[key] = { xyz.at(1), xyz.at(2), xyz.at(3) };
							}
						}
						fp["models"].push_back(model);
					}
					if (graphics.contains(type) && (item.value("layer").ends_with(".Cu") || item.value("layer") == "Edge.Cuts")) {
						simple = false;
					}
					if ((type.starts_with("fp_") && !graphics.contains(type)) || type == "image" || type == "dimension") {
						simple = false;
					}
					if (type == "property" && item.children.empty() && item.at(1).starts_with("ki_")) {
						continue; // KiCad metadata without geometry, e.g. ki_fp_filters.
					}
					if (type == "property" || type == "fp_text") {
						if (!item.find("at")) {
							simple = false;
						}
					}
					if (type == "property") {
						if (item.at(1) == "Reference") {
							fp["ref"] = item.at(2);
							if (item.find("at") && silk::layer(item.value("layer"))) {
								fp["reference"] = silk::reference(item);
								legends.reference_sides[id] = e.value("layer") == "F.Cu" ? item.value("layer") : flip_layer(item.value("layer"));
							}
						}
						if (item.at(1) == "PCBStudio.Part") {
							fp["authoredPart"] = item.at(2);
						}
						if (item.at(1) == "Manufacturer" || item.at(1) == "MPN") {
							fp[item.at(1) == "MPN" ? "mpn" : "manufacturer"] = item.at(2);
						}
						if (item.at(1) == "Value") {
							fp["value"] = item.at(2);
						}
					}
					if (type == "zone" || type == "group") {
						simple = false;
					}
					if (type != "pad") {
						continue;
					}
					static const std::set<string> types = { "smd", "thru_hole", "np_thru_hole" };
					static const std::set<string> shapes = { "circle", "oval", "rect", "roundrect" };
					if (!types.contains(item.at(2)) || !shapes.contains(item.at(3)) || item.find("padstack") || item.find("primitives") || item.find("chamfer")) {
						simple = false;
					}
					auto &loc = item.get("at");
					Json layers = Json::array();
					for (const auto &l : item.get("layers").atoms) {
						if (l.text != "layers") {
							layers.push_back(l.text);
						}
					}

					const auto pad_id = item.value("uuid");
					bool copper_pad = std::any_of(layers.begin(), layers.end(), [](const Json &l) { return l.get_ref<const string &>().ends_with(".Cu"); });
					bool assignable = copper_pad && !item.at(1).empty() && item.at(2) != "np_thru_hole" && valid_uuid(pad_id) &&
							copper.uuids.contains(pad_id) && copper.uuids.at(pad_id) == 1;
					fp["pads"].push_back({ { "id", pad_id }, { "netEditable", assignable }, { "pinType", item.value("pintype", "passive") }, { "number", item.at(1) },
							{ "layers", layers }, { "kind", item.at(2) }, { "shape", item.at(3) }, { "local", xy(loc) },
							{ "angle", degrees(at_angle(loc)) },
							{ "drillSize", drill_size(item) }, { "roundRatio", item.value("roundrect_rratio", "0") },
							{ "simpleCopper", types.contains(item.at(2)) && shapes.contains(item.at(3)) && !item.find("padstack") && !item.find("primitives") && !item.find("chamfer") && !(item.find("drill") && item.get("drill").find("offset")) },
							{ "size", xy(item.get("size")) }, { "net", item.value("net") } });
				}
				fp["editable"] = simple;
				geometry::attach(fp, e, source, geometry_profiles, group_store.blocked(id), zones);
				fp = materialize(fp, pose(fp));
				footprints.emplace(id, std::move(e));
				data["footprints"].push_back(std::move(fp));
			}
			if (kind == "segment" || kind == "via") {
				copper.read(e, data);
			} else if ((kind == "gr_line" || kind == "gr_rect") && e.value("layer") == "Edge.Cuts") {
				data["outline"].push_back({ { "id", e.value("uuid") }, { "kind", kind }, { "start", xy(e.get("start")) },
						{ "end", xy(e.get("end")) }, { "layer", e.value("layer") }, { "net", e.value("net") } });
			}
		}
		data["geometryProfiles"] = std::move(geometry_profiles.values);
		data["geometryVersion"] = 1;
		data["groups"] = group_store.data;
	}

	const Json &original(const string &id) const {
		require(indices.contains(id), "unknown footprint UUID");
		return data.at("footprints").at(indices.at(id));
	}
	string render(const Json &placements, const Json &edits, const Json &items, const Json &mechanical, const Json &silk_items, const Json &design_data) const {
		Patches patches = source_patches;
		for (const auto &[id, p] : placements.items()) {
			if (p != pose(original(id))) {
				auto &original_part = footprints.at(id);
				patches.footprint(original_part, p);
				if (p.contains("modelPath")) {
					auto model = original_part.find("model");
					if (p.at("modelPath") == "") {
						patches.erase(*model);
					} else if (model) {
						patches.set(model->atoms.at(1), zones::quote(p.at("modelPath")));
					} else {
						patches.insert(original_part.end - 1, "\n    (model " + zones::quote(p.at("modelPath")) + ")");
					}
				}
				if (p.contains("ref")) {
					for (auto &item : original_part.children) {
						if (item.at(0) == "property" && item.at(1) == "Reference") {
							patches.set(item.atoms.at(2), zones::quote(p.at("ref")));
						}
					}
				}

				if (p.contains("value")) {
					for (auto &item : original_part.children) {
						if (item.at(0) == "property" && item.at(1) == "Value") {
							patches.set(item.atoms.at(2), zones::quote(p.at("value")));
						}
					}
				}
			}
		}
		copper.render(patches, edits);
		pours.render(patches, source, data.at("zoneItems"), items, copper.insertion);
		mechanics.render(patches, data.at("mechanical"), mechanical, copper.insertion);
		legends.render(patches, data.at("silk"), silk_items, placements, copper.insertion);
		metadata.render(patches, design_data, copper.insertion);
		return patches.apply(source);
	}
};
} // namespace pcb
