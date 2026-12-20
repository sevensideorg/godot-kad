#pragma once
#include "parts.hpp"

namespace pcb::netlist {
inline bool accepts(const string &op) {
	return op == "addNet" || op == "renameNet" || op == "deleteNet" || op == "assignPadNet";
}

// Numeric codes and pad UUIDs occupy disjoint key spaces. Keep the original
// value so undo and edits back to the source can remove the patch entirely.
inline void put(Json &edits, const Json &change, bool undo) {
	string key = change.at("id");
	const auto &value = change.at(undo ? "beforeNet" : "afterNet");
	if (value == change.at("originalNet")) {
		edits.erase(key);
	} else {
		edits[key] = { { "original", change.at("originalNet") }, { "value", value } };
	}
}

// Retain the original source offsets. A pad assignment can coexist with
// position/flip patches, and an edited zone uses its new net name on encode.
inline std::unique_ptr<Board> build(const Json &state, const Json &members, const Json &edits, bool saved = false) {
	const auto &raw = state.at("original").get_ref<const string &>();
	const auto &stack = state.at(saved ? "savedStack" : "stackup");
	auto board = parts::build(raw, members, stack);
	if (edits.empty()) {
		return board;
	}
	auto &patch = board->source_patches;
	auto &names = board->pours.nets;
	auto &codes = board->copper.nets;
	Json list = Json::array();
	for (auto &n : board->data.at("nets")) {
		const string id = n.at("id");
		if (!edits.contains(id) || !edits.at(id).at("value").is_null()) {
			list.push_back(n);
		}
	}
	string extra;
	for (auto &[id, entry] : edits.items()) {
		if (valid_uuid(id)) {
			continue;
		}
		const auto &v = entry.at("value");
		if (v.is_null()) {
			patch.erase(board->net_fields.at(id));
			codes.erase(id);
			names.erase(id);
			continue;
		}
		names[id] = v.get<string>();
		codes.insert(id);
		if (board->net_fields.contains(id)) {
			patch.set(board->net_fields.at(id).atoms.at(2), zones::quote(names.at(id)));
		} else {
			extra += "\n  (net " + id + " " + zones::quote(names.at(id)) + ")";
			list.push_back({ { "id", id }, { "name", v } });
		}
	}
	if (!extra.empty()) {
		patch.insert(board->net_position, extra);
	}
	for (auto &n : list) {
		string id = n.at("id");
		if (names.contains(id)) {
			n["name"] = names.at(id);
		}
	}
	board->data["nets"] = std::move(list);
	for (auto &fp : board->data.at("footprints")) {
		size_t index = 0;
		for (const auto &e : board->footprints.at(fp.at("id").get<string>()).children) {
			if (e.at(0) != "pad") {
				continue;
			}
			auto &pad = fp["pads"].at(index++);
			string id = pad.at("id");
			if (edits.contains(id) && valid_uuid(id)) {
				pad["net"] = edits.at(id).at("value");
			}
			string net = pad.at("net");
			if (!(valid_uuid(id) && edits.contains(id)) && !edits.contains(net)) {
				continue;
			}
			const auto *field = e.find("net");
			if (net.empty() || net == "0") {
				if (field) {
					patch.erase(*field);
				}
			} else {
				string text = "(net " + net + " " + zones::quote(names.at(net)) + ")";
				if (field) {
					patch.edits[field->start] = { field->end - field->start, text };
				} else {
					patch.insert(e.end - 1, " " + text);
				}
			}
		}
	}
	return board;
}

inline Json usage(const Board &board, const Json &data) {
	Json used = Json::object();
	for (auto &n : data.at("nets")) {
		string id = n.at("id");
		used[id] = { { "pads", 0 }, { "tracks", 0 }, { "vias", 0 }, { "zones", 0 }, { "other", board.other_nets.contains(id) ? 1 : 0 } };
	}
	auto count = [&](const Json &item, const string &field) {
		string id = item.at("net");
		if (used.contains(id)) {
			used[id][field] = used.at(id).at(field).get<int>() + 1;
		}
	};
	for (auto &fp : data.at("footprints")) {
		for (auto &pad : fp.at("pads")) {
			count(pad, "pads");
		}
	}
	for (auto &track : data.at("segments")) {
		count(track, "tracks");
	}
	for (auto &arc : data.at("preview3D").at("arcs")) {
		count(arc, "tracks");
	}
	for (auto &via : data.at("vias")) {
		count(via, "vias");
	}
	for (auto &zone : data.at("zoneItems")) {
		count(zone, "zones");
	}
	return used;
}

inline void validate_name(const string &name) {
	require(!name.empty() && name.size() <= 255 && name.front() != ' ' && name.back() != ' ' &&
					std::none_of(name.begin(), name.end(), [](unsigned char c) { return c < 32 || c == 127; }),
			"Use a nonempty net name without outer spaces or control characters (255 UTF-8 bytes maximum)");
}

inline Json edit(const Board &board, const Json &state, Json &ops) {
	require(board.data.at("netEditingEnabled") == true, "Cannot edit nets on grouped boards or boards with unsupported zones or net tables");
	auto names = board.pours.nets;
	auto data = board.data;
	board.copper.inspect(data, state.at("copper"));
	data["zoneItems"] = state.at("pours");
	std::map<string, std::pair<Json *, string>> pads;
	for (auto &fp : data.at("footprints")) {
		for (auto &pad : fp.at("pads")) {
			if (pad.at("netEditable") == true) {
				pads.emplace(pad.at("id").get<string>(), std::make_pair(&pad, fp.at("ref").get<string>() + "." + pad.at("number").get<string>()));
			}
		}
	}
	Json changes = Json::array();
	const auto &edits = state.at("netEdits");
	std::set<string> targets, removed;
	int next = 1;
	for (auto &[id, name] : names) {
		next = std::max(next, std::stoi(id) + 1);
	}
	for (auto &op : ops) {
		string kind = op.at("op");
		require(accepts(kind), "Keep net and pad operations in a separate plan", 2);
		if (kind == "addNet" && !op.contains("id")) {
			op["id"] = std::to_string(next++);
		}
		string id = op.at("id");
		require(targets.insert(id).second, "Duplicate net or pad target", 2);
		Json before = nullptr, after = nullptr;
		string ref;
		if (kind == "assignPadNet") {
			require(op.size() == 3 && op.contains("net"), "Expected pad UUID and net code", 2);
			require(pads.contains(id), "Choose a numbered copper pad with a unique UUID");
			auto &[pad, label] = pads.at(id);
			before = pad->at("net");
			string code = op.at("net");
			after = code == "0" ? "" : code;
			(*pad)["net"] = after;
			ref = label;
		} else {
			require(!id.empty() && id.size() <= 9 && id.front() != '0' && id.find_first_not_of("0123456789") == string::npos, "Use a positive net code, net 0 is reserved");
			if (kind == "addNet") {
				require(!names.contains(id), "Net code already exists");
				next = std::max(next, std::stoi(id) + 1);
			} else {
				require(names.contains(id), "Unknown net code");
				before = names.at(id);
			}
			if (kind == "deleteNet") {
				require(op.size() == 2, "Delete expects only a net code", 2);
				removed.insert(id);
				names.erase(id);
			} else {
				require(op.size() == 3 && op.contains("name"), "Expected a net name", 2);
				string name = op.at("name");
				validate_name(name);
				after = name;
				names[id] = name;
			}
			ref = kind == "deleteNet" ? before.get<string>() : after.get<string>();
		}
		if (before != after) {
			changes.push_back({ { "op", kind }, { "id", id }, { "ref", ref }, { "beforeNet", before }, { "afterNet", after },
					{ "originalNet", edits.contains(id) ? edits.at(id).at("original") : before } });
		}
	}
	std::set<string> unique;
	for (auto &[id, name] : names) {
		require(unique.insert(name).second, "Duplicate net name: " + name);
	}
	auto used = removed.empty() ? Json::object() : usage(board, data);
	for (auto &id : removed) {
		for (auto &[field, n] : used.at(id).items()) {
			require(n == 0, "Net still used by " + field + ". Reassign or remove them before deleting it.");
		}
	}
	for (auto &change : changes) {
		if (change.at("op") != "assignPadNet") {
			continue;
		}
		string before = change.at("beforeNet"), after = change.at("afterNet");
		require(after.empty() || names.contains(after), "Unknown target net");
		change["beforeName"] = board.pours.nets.contains(before) ? board.pours.nets.at(before) : "";
		change["afterName"] = after.empty() ? "" : names.at(after);
	}
	return changes;
}
} // namespace pcb::netlist
