#pragma once
#include "board.hpp"

#include <memory>

namespace pcb::parts {
inline bool accepts(const string &op) {
	return op == "replaceFootprint" || op == "addFootprint" || op == "duplicateFootprint" || op == "deleteFootprint";
}

inline string upper(string ref) {
	for (auto &c : ref) {
		c = std::toupper(static_cast<unsigned char>(c));
	}
	return ref;
}

inline void check_ref(const string &ref) {
	require(!ref.empty() && ref.size() <= 64 && std::isalpha(static_cast<unsigned char>(ref.front())) &&
					ref.find_first_not_of("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-") == string::npos,
			"Use a reference starting with a letter, for example R12");
}

// Insert only footprint children. Never copy a schematic association, the
// old UUIDs, or electrical assignments into a new, independent board part.
inline string instantiate(const string &raw, const string &package, const string &id, const string &ref, const Json &value, bool library, bool archive = false) {
	using zones::quote;
	require(valid_uuid(id), "Expected lowercase footprint UUID", 2);
	check_ref(ref);
	require(!raw.empty() && raw.size() <= 2 * 1024 * 1024, "Expected a footprint up to 2 MiB");
	require(!package.empty() && package.size() <= 512 && !mechanical::hole_name(package), "Invalid footprint package");
	require(value.is_null() || (value.is_string() && value.get_ref<const string &>().size() <= 512), "Invalid footprint value", 2);
	for (const auto &field : { package, value.is_null() ? string() : value.get<string>() }) {
		require(std::none_of(field.begin(), field.end(), [](unsigned char c) { return c < 32; }), "Invalid footprint text");
	}
	const auto root = Parser(raw).parse("footprint");
	require(root.atoms.size() == 2 && (root.value("layer") == "F.Cu" || root.value("layer") == "B.Cu"), "Unsupported footprint layer or flags");
	if (library) {
		require(root.value("version") == "20241229" && root.value("layer") == "F.Cu" && !root.find("at"), "Expected a KiCad 9 front-side .kicad_mod");
		require(package.ends_with(":" + root.at(1)), "Footprint name does not match its library entry");
	}
	string text = "(footprint " + quote(package) + " (layer " + quote(root.value("layer")) + ") (uuid " + quote(id) + ")";
	text += library ? " (at 0 0)" : " " + raw.substr(root.get("at").start, root.get("at").end - root.get("at").start);
	size_t counter = 0, pads = 0;
	bool reference = false, has_value = false;
	for (auto &e : root.children) {
		const auto &kind = e.at(0);
		static const std::set<string> skip = { "version", "generator", "generator_version", "layer", "at", "uuid", "locked", "path", "sheetname", "sheetfile", "timestamp", "tstamp", "embedded_fonts", "embedded_files", "members", "group_id" };
		if (skip.contains(kind)) {
			continue;
		}
		bool object = kind == "property" || kind == "pad" || kind.starts_with("fp_") || (archive && kind == "zone");
		static const std::set<string> metadata = { "descr", "tags", "attr", "model", "clearance", "zone_connect", "thermal_width", "thermal_gap", "solder_mask_margin", "solder_paste_margin", "solder_paste_ratio", "solder_paste_margin_ratio", "allow_soldermask_bridges", "private_layers", "autoplace_cost90", "autoplace_cost180" };
		require(object || metadata.contains(kind), "Unsupported footprint field: " + kind);
		require(archive || e.value("layer") != "Edge.Cuts", "Footprints with board cutouts cannot be added");
		Patches patches;
		if (kind == "property") {
			require(e.atoms.size() == 3, "Expected footprint property name and value");
		}
		if (kind == "property" && e.at(1) == "Reference") {
			require(!reference, "Duplicate reference property");
			reference = true;
			patches.set(e.atoms.at(2), quote(ref));
		}
		if (kind == "property" && e.at(1) == "Value") {
			require(!has_value, "Duplicate value property");
			has_value = true;
			if (!value.is_null()) {
				patches.set(e.atoms.at(2), quote(value));
			}
		}
		if (kind == "pad") {
			++pads;
			require(e.atoms.size() == 4, "Unsupported pad flags");
			const auto &size = e.get("size");
			require(nm(size.at(1)) > 0 && nm(size.at(2)) > 0, "Expected positive pad dimensions");
			for (auto &child : e.children) {
				auto &key = child.at(0);
				if (key == "net" || key == "pinfunction" || key == "pintype") {
					patches.erase(child);
				}
			}
		}
		if (object) {
			require(++counter <= 16384, "Footprint has too many objects");
			for (auto &child : e.children) {
				if (child.at(0) == "uuid" || child.at(0) == "tstamp") {
					patches.erase(child);
				}
			}
			patches.insert(e.end - 1, " (uuid " + quote(mechanical::sibling(id, counter)) + ")");
		}
		string body = raw.substr(e.start, e.end - e.start);
		for (auto &[pos, patch] : patches.edits) {
			body.replace(pos - e.start, patch.first, patch.second);
		}
		text += "\n    " + body;
	}
	require(reference && has_value && pads > 0, "A footprint needs Reference, Value and at least one pad");
	return text + ")";
}

inline Json parse_one(const string &text, bool archive = false) {
	Board sample("(kicad_pcb (version 20241229) (layers (0 \"F.Cu\" signal) (2 \"B.Cu\" signal)) " + text + ")");
	require(sample.data.at("footprints").size() == 1, "Expected exactly one footprint");
	auto fp = sample.data.at("footprints").front();
	require(archive || fp.at("editable") == true, "Unsupported pad or footprint geometry");
	return fp;
}

inline Json preview(const Json &req) {
	bool archive = req.value("archive", false);
	return parse_one(instantiate(req.at("module"), req.at("package"), "abc12345-0000-4000-8000-000000000000", "U1", nullptr, true, archive), archive);
}

// Rebuild source offsets only for changes to membership. A null entry
// removes an original part. New parts have immutable local geometry and
// use the same pose patches as the original board.
inline std::unique_ptr<Board> build(const string &source, const Json &members, const Json &stack) {
	if (members.empty()) {
		return std::make_unique<Board>(source, stack);
	}
	auto root = Parser(source).parse();
	Patches patches;
	for (auto &e : root.children) {
		if (e.at(0) != "footprint") {
			continue;
		}
		auto id = e.value("uuid");
		if (members.contains(id)) {
			const auto &member = members.at(id);
			if (member.is_null()) {
				patches.erase(e);
			} else if (member.is_object()) {
				patches.edits[e.start] = { e.end - e.start, member.at("source").get<string>() };
			}
		}
	}
	string added;
	for (auto &item : members) {
		if (item.is_string()) {
			added += "\n  " + item.get<string>() + "\n";
		}
	}
	patches.insert(root.end - 1, added);
	return std::make_unique<Board>(patches.apply(source), stack);
}

inline void put(Json &members, const Json &c, bool undo) {
	const string id = c.at("id");
	bool present = !c.at(undo ? "beforeFootprint" : "afterFootprint").is_null();
	const auto &raw = c.at("partSource");
	if (c.contains("previousSource")) {
		auto &v = undo ? c.at("previousSource") : raw;
		if (v.is_null()) {
			members.erase(id);
		} else {
			members[id] = v;
		}
		return;
	}
	if (raw.is_object() && !present) {
		members[id] = nullptr;
		return;
	}
	// Original parts are present by default. Inserted parts are absent by default.
	if (present == raw.is_null()) {
		members.erase(id);
	} else {
		members[id] = raw;
	}
}

// Only replace plain, one-pad-per-pin parts. Reuse the original pad UUIDs
// and source nets so existing net overrides and their undo records stay valid.
inline Json replace(const Board &board, const Json &state, const Json &op) {
	require(op.size() == 4 && op.contains("package") && op.contains("module"), "Expected id, package and module", 2);
	string id = op.at("id");
	auto &fp = board.original(id);
	auto &place = state.at("placements").at(id);
	auto current = materialize(fp, place);
	auto &old = board.footprints.at(id);
	require(current.at("movable") == true && !old.find("path") && fp.at("dnp") == false && fp.at("inBom") == true, "Cannot replace a locked, linked or excluded part");
	std::map<string, const Expr *> pads;
	for (auto &field : old.children) {
		if (field.at(0) == "property") {
			require(field.at(1) == "Reference" || field.at(1) == "Value", "Replacement would discard custom fields");
		}
		if (field.at(0) == "pad") {
			require(pads.emplace(field.at(1), &field).second && valid_uuid(field.value("uuid")) && !field.at(1).empty(), "Expected unique numbered pads with UUIDs");
		}
	}
	string text = instantiate(op.at("module"), op.at("package"), id, fp.at("ref"), fp.at("value"), true);
	auto root = Parser(text).parse("footprint");
	Patches patch;
	for (auto &pad : root.children) {
		if (pad.at(0) != "pad") {
			continue;
		}
		string number = pad.at(1);
		require(pads.contains(number), "New footprint has an unmatched pin: " + number);
		auto &source = *pads.at(number);
		require(source.at(2) == pad.at(2), "Pad technology changed");
		patch.set(pad.get("uuid").atoms.at(1), zones::quote(source.value("uuid")));
		string extra;
		for (auto key : { "net", "pinfunction", "pintype" }) {
			if (auto field = source.find(key)) {
				extra += " " + board.source.substr(field->start, field->end - field->start);
			}
		}
		if (!extra.empty()) {
			patch.insert(pad.end - 1, extra);
		}
		pads.erase(number);
	}
	require(pads.empty(), "New footprint is missing pins");
	text = patch.apply(text);
	auto after = parse_one(text);
	require(after.at("flippable") == true || place.at("layer") == "F.Cu", "Unsupported back-side replacement");
	for (auto &pad : after["pads"]) {
		require(pad.at("netEditable") == true, "Ambiguous replacement pad");
		string key = pad.at("id");
		if (state.at("netEdits").contains(key)) {
			pad["net"] = state.at("netEdits").at(key).at("value");
		}
	}
	auto previous = state.at("members").value(id, Json(nullptr));
	Json raw = previous.is_string() ? Json(text) : Json{ { "source", text } };
	return { { "op", "replaceFootprint" }, { "id", id }, { "ref", fp.at("ref") }, { "beforeFootprint", current }, { "afterFootprint", materialize(after, place) }, { "beforePose", place }, { "afterPose", place }, { "partSource", raw }, { "previousSource", previous } };
}

inline Json edit(const Board &board, const Json &state, const Json &op, std::set<string> &refs) {
	const string kind = op.at("op"), id = op.at("id");
	require(board.data.at("partsEnabled") == true, "Cannot change footprint membership on grouped boards or unsupported zones");
	if (kind == "replaceFootprint") {
		return replace(board, state, op);
	}
	if (kind == "deleteFootprint") {
		require(op.size() == 2, "Delete expects just a footprint ID", 2);
		auto fp = materialize(board.original(id), state.at("placements").at(id));
		require(fp.at("movable") == true, "Cannot delete a locked or unsupported footprint");
		return { { "op", kind }, { "id", id }, { "ref", fp.at("ref") }, { "beforeFootprint", fp }, { "afterFootprint", nullptr },
			{ "partSource", state.at("members").contains(id) ? state.at("members").at(id) : Json(nullptr) } };
	}
	bool library = kind == "addFootprint";
	string ref = op.at("ref");
	require(refs.insert(upper(ref)).second, "Reference already used: " + ref);
	require(!state.at("members").contains(id) && !board.copper.uuids.contains(id), "Footprint UUID already used");
	string package, raw;
	Json place;
	if (library) {
		require(op.size() == 6u + op.contains("value") + op.contains("symbol") + op.contains("model") + op.contains("sheet") + op.contains("layer") + op.contains("definition"), "Expected id, package, module, ref, position and optional value", 2);
		package = op.at("package").get<string>();
		raw = op.at("module").get<string>();
	} else {
		require(op.size() == 5u + op.contains("value"), "Expected id, source, ref, position and optional value", 2);
		string source = op.at("source");
		const auto &fp = board.original(source);
		require(fp.at("editable") == true, "Unsupported source footprint");
		package = fp.at("package").get<string>();
		auto &e = board.footprints.at(source);
		raw = board.source.substr(e.start, e.end - e.start);
		place = state.at("placements").at(source);
		if (op.contains("value")) {
			place.erase("value");
		}
	}
	string text = instantiate(raw, package, id, ref, op.value("value", Json(nullptr)), library, library);
	auto fp = parse_one(text, library);
	if (library) {
		place = pose(fp);
	}
	if (op.contains("layer")) {
		require(library && (op.at("layer") == "F.Cu" || op.at("layer") == "B.Cu"), "Expected mounting F.Cu/B.Cu", 2);
		require(op.at("layer") == "F.Cu" || fp.at("flippable") == true, "Unsupported back mounting");
		place["layer"] = op.at("layer");
	}
	place["position"] = Copper::point(op.at("position"));
	place["locked"] = false;
	fp = materialize(fp, place);
	return { { "op", kind }, { "id", id }, { "ref", ref }, { "beforeFootprint", nullptr }, { "afterFootprint", fp }, { "afterPose", place }, { "partSource", text } };
}
} // namespace pcb::parts
