#include "assist.hpp"
#include "circuit.hpp"
#include "command_views.hpp"
#include "guides.hpp"
#include "netlist.hpp"
#include "part_checks.hpp"
#include "placement_routing.hpp"

#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <random>
#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <unistd.h>
#endif

namespace pcb {
namespace fs = std::filesystem;

string load(const fs::path &path) {
	std::ifstream file(path, std::ios::binary);
	require(file.good(), "cannot open file", 3);
	require(fs::file_size(path) <= 128 * 1024 * 1024, "file exceeds early release limit");
	string result((std::istreambuf_iterator<char>(file)), {});
	require(!file.bad(), "read failed", 3);
	return result;
}

void replace_file(const fs::path &path, const string &contents, const string *expected = nullptr) {
	auto tmp = path;
	tmp += ".pcb-tmp-" + std::to_string(std::random_device{}());
	bool created = false;
	try {
#ifdef _WIN32
		HANDLE h = CreateFileW(tmp.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
		require(h != INVALID_HANDLE_VALUE, "temporary create failed: " + std::to_string(GetLastError()), 3);
		created = true;
		DWORD count = 0;
		bool ok = WriteFile(h, contents.data(), static_cast<DWORD>(contents.size()), &count, nullptr) && count == contents.size() && FlushFileBuffers(h);
		CloseHandle(h);
#else
		int fd = open(tmp.c_str(), O_WRONLY | O_CREAT | O_EXCL, 0600);
		require(fd >= 0, "cannot create temporary file", 3);
		created = true;
		size_t done = 0;
		while (done < contents.size()) {
			auto n = write(fd, contents.data() + done, contents.size() - done);
			if (n < 0 && errno == EINTR) {
				continue;
			}
			if (n <= 0) {
				break;
			}
			done += n;
		}
		bool ok = done == contents.size() && fsync(fd) == 0;
		if (close(fd) != 0) {
			ok = false;
		}
#endif
		require(ok, "disk sync failed", 3);
		if (expected) {
#ifndef _WIN32
			fs::permissions(tmp, fs::status(path).permissions());
#endif
			require(load(path) == *expected, "external file modification; save refused", 4);
		}
#ifdef _WIN32
		require(MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH),
				"atomic replacement failed", 3);
#else
		fs::rename(tmp, path);
		// Persist the directory entry as well as the new file contents.
		int parent = open(path.has_parent_path() ? path.parent_path().c_str() : ".", O_RDONLY | O_DIRECTORY);
		if (parent >= 0) {
			fsync(parent);
			close(parent);
		}
#endif
	} catch (...) {
		std::error_code ignored;
		if (created) {
			fs::remove(tmp, ignored);
		}
		throw;
	}
}

struct Session {
	fs::path path, checkpoint;
	string key;
	std::unique_ptr<Board> board;
	Json state;
	int guide_revision = -1;
	std::vector<drc::Shape> guide_shapes;
	Json guide_rules;
	string current_bytes() const { return board->render(state.at("placements"), state.at("copper"), state.at("pours"), state.at("mechanical"), state.at("silk"), state.at("design")); }
	string saved_bytes() const {
		auto &members = state.at("savedMembers");
		auto old = state.at("stackup") == state.at("savedStack") && members == state.at("members") && state.at("netEdits") == state.at("savedNetEdits") ? nullptr : netlist::build(state, members, state.at("savedNetEdits"), true);
		return (old ? *old : *board).render(state.at("saved"), state.at("savedCopper"), state.at("savedPours"), state.at("savedMechanical"), state.at("savedSilk"), state.at("savedDesign"));
	}
	fs::path previous() const { return key + ".previous.json"; }
	Session(const string &file, const string &id, bool rescue = false, bool older = false) :
			path(std::u8string(file.begin(), file.end())), checkpoint(id + ".json"), key(id) {
		require(id.size() == 64 && id.find_first_not_of("0123456789abcdef") == string::npos, "bad session ID", 2);
		if (!rescue) {
			require(fs::is_regular_file(path) && fs::hard_link_count(path) == 1, "board must be a regular file without hard links");
		}
		auto raw = rescue ? string() : load(path);
		auto source = older ? previous() : checkpoint;
		require(!rescue || fs::exists(source), "No checkpoint for the requested generation", 3);
		if (fs::exists(source)) {
			state = Json::parse(load(source), nullptr, false);
			require(state.is_object() && state.contains("original") && state.contains("revision"), "Damaged checkpoint. Recover the previous generation to a new board.", 3);
			if (!state.contains("stackup")) {
				state["stackup"] = state["savedStack"] = nullptr;
			}
			if (!state.contains("members")) {
				state["members"] = state["savedMembers"] = Json::object();
			}
			if (!state.contains("netEdits")) {
				state["netEdits"] = state["savedNetEdits"] = Json::object();
			}
			board = netlist::build(state, state.at("members"), state.at("netEdits"));
			// Upgrade 0.1 position-only checkpoints, including their undo stack.
			if (!state.contains("placements")) {
				auto upgrade = [this](const string &id, const Json &pos) {
					auto p = pose(board->original(id));
					p["position"] = pos;
					return p;
				};
				state["placements"] = state.at("positions");
				state.erase("positions");
				for (auto key : { "saved", "placements" }) {
					for (auto &[id, pos] : state.at(key).items()) {
						pos = upgrade(id, pos);
					}
				}
				for (auto &entry : state.at("history")) {
					for (auto &c : entry.at("changes")) {
						c["op"] = "move";
						c["beforePose"] = upgrade(c.at("id"), c.at("before"));
						c["afterPose"] = upgrade(c.at("id"), c.at("after"));
					}
				}
			}
			if (!state.contains("copper")) {
				state["copper"] = Json::object();
				state["savedCopper"] = Json::object();
			}
			if (!state.contains("pours")) {
				state["pours"] = state["savedPours"] = board->data.at("zoneItems");
			}
			if (!state.contains("mechanical")) {
				state["mechanical"] = state["savedMechanical"] = board->data.at("mechanical");
			}
			if (!state.contains("silk")) {
				state["silk"] = state["savedSilk"] = board->data.at("silk");
			}
			if (!state.contains("design")) {
				state["design"] = state["savedDesign"] = board->data.at("design");
			}
			if (!rescue && raw != saved_bytes()) {
				require(raw == current_bytes(), "Board changed outside the session. Use Recover to create a separate board.", 4);
				mark_saved(state);
			}
		} else {
			board = std::make_unique<Board>(raw);
			Json initial = Json::object();
			for (auto &fp : board->data["footprints"]) {
				initial[fp["id"].get<string>()] = pose(fp);
			}
			state = { { "revision", 0 }, { "original", raw }, { "stackup", nullptr }, { "placements", std::move(initial) },
				{ "netEdits", Json::object() }, { "members", Json::object() }, { "copper", Json::object() },
				{ "design", board->data.at("design") }, { "silk", board->data.at("silk") },
				{ "mechanical", board->data.at("mechanical") }, { "pours", board->data.at("zoneItems") },
				{ "history", Json::array() }, { "cursor", 0 }, { "applied", Json::object() } };
			mark_saved(state);
		}
	}
	int revision() const { return state.at("revision").get<int>(); }

	// Keep legacy checkpoint names while sharing the saved-state definition.
	static constexpr std::pair<const char *, const char *> saved_fields[] = {
		{ "placements", "saved" }, { "members", "savedMembers" }, { "netEdits", "savedNetEdits" },
		{ "copper", "savedCopper" }, { "pours", "savedPours" }, { "mechanical", "savedMechanical" },
		{ "stackup", "savedStack" }, { "silk", "savedSilk" }, { "design", "savedDesign" }
	};
	static void mark_saved(Json &snapshot) {
		for (auto [current, saved] : saved_fields) {
			snapshot[saved] = snapshot.at(current);
		}
	}
	bool dirty() const {
		for (auto [current, saved] : saved_fields) {
			if (state.at(current) != state.at(saved)) {
				return true;
			}
		}
		return false;
	}

	void write_change(Json &next, const Json &c, bool undo = false) const {
		string id = c.at("id");
		if (c.contains("afterSymbolPositions")) {
			next["design"]["symbols"] = c.at(undo ? "beforeSymbolPositions" : "afterSymbolPositions");
		}
		if (c.contains("afterClasses")) {
			next["design"]["classes"] = c.at(undo ? "beforeClasses" : "afterClasses");
		}
		auto put = [&](Json &items, const Json &value) {
			if (value.is_null()) {
				items.erase(id);
			} else {
				items[id] = value;
			}
		};
		if (c.contains("collection")) {
			string key = c.at("collection");
			auto &data = next["design"];
			if (!data.contains(key)) {
				data[key] = Json::object();
			}
			put(data[key], c.at(undo ? "beforeRecord" : "afterRecord"));
			if (data[key].empty()) {
				data.erase(key);
			}
			if (!c.contains("afterFootprint")) {
				return;
			}
		}
		if (c.contains("afterSymbol")) {
			put(next["design"]["symbols"], c.at(undo ? "beforeSymbol" : "afterSymbol"));
		}
		if (c.contains("afterStack")) {
			next["stackup"] = c.at(undo ? "beforeStack" : "afterStack");
		} else if (c.contains("afterNet")) {
			netlist::put(next["netEdits"], c, undo);
		} else if (c.contains("afterClasses") || c.at("op") == "moveSymbol") {
			return;
		} else if (c.contains("afterFootprint")) {
			if (c.contains("padEdits")) {
				for (auto &[pad, value] : c.at("padEdits").items()) {
					if (undo) {
						next["netEdits"][pad] = value;
					} else {
						next["netEdits"].erase(pad);
					}
				}
			}
			parts::put(next["members"], c, undo);
			const auto &fp = c.at(undo ? "beforeFootprint" : "afterFootprint");
			if (fp.is_null()) {
				next["placements"].erase(id);
			} else {
				next["placements"][id] = c.value(undo ? "beforePose" : "afterPose", pose(fp));
			}
		} else if (c.contains("afterSilk")) {
			put(next["silk"], c.at(undo ? "beforeSilk" : "afterSilk"));
		} else if (c.contains("afterMechanical")) {
			put(next["mechanical"], c.at(undo ? "beforeMechanical" : "afterMechanical"));
		} else if (c.contains("afterZone")) {
			put(next["pours"], c.at(undo ? "beforeZone" : "afterZone"));
		} else if (c.contains("afterCopper")) {
			board->copper.put(next["copper"], id, c.at(undo ? "beforeCopper" : "afterCopper"));
		} else {
			next["placements"][id] = c.at(undo ? "beforePose" : "afterPose");
		}
	}

	void publish(Json next) {
		std::unique_ptr<Board> updated;
		if (next.at("stackup") != state.at("stackup") || next.at("members") != state.at("members") || next.at("netEdits") != state.at("netEdits")) {
			updated = netlist::build(next, next.at("members"), next.at("netEdits"));
		}
		const auto bytes = next.dump();
		require(bytes.size() <= 128 * 1024 * 1024, "checkpoint size limit");
		// Keep the last acknowledged state even if the new checkpoint is damaged.
		replace_file(previous(), state.dump());
		replace_file(checkpoint, bytes);
		if (updated) {
			board = std::move(updated);
		}
		state = std::move(next);
	}
	Json history() const {
		auto cursor = state.at("cursor").get<size_t>();
		auto entries = state.at("history");
		for (auto &entry : entries) {
			for (auto &change : entry.at("changes")) {
				if (change.contains("afterFootprint")) {
					for (auto key : { "partSource", "previousSource", "padEdits", "beforeFootprint", "afterFootprint", "afterPose" }) {
						change.erase(key);
					}
				}
				if (change.contains("afterZone")) {
					for (auto key : { "beforeZone", "afterZone" }) {
						if (change.at(key).is_object()) {
							change[key].erase("fills");
						}
					}
				}
			}
		}
		return { { "cursor", cursor }, { "transactions", entries },
			{ "undo", cursor > 0 ? entries.at(cursor - 1).at("transaction") : Json(nullptr) },
			{ "redo", cursor < entries.size() ? entries.at(cursor).at("transaction") : Json(nullptr) } };
	}
	Json status() const {
		const auto &base = board->data;
		auto cursor = state.at("cursor").get<size_t>();
		const auto &entries = state.at("history");
		Json counts = { { "footprints", base.at("footprints").size() }, { "pads", 0 }, { "nets", base.at("nets").size() },
			{ "segments", base.at("segments").size() }, { "vias", base.at("vias").size() }, { "arcs", base.at("preview3D").at("arcs").size() },
			{ "zones", state.at("pours").size() }, { "mechanical", state.at("mechanical").size() }, { "silk", state.at("silk").size() } };
		for (const auto &fp : base.at("footprints")) counts["pads"] = counts.at("pads").get<size_t>() + fp.at("pads").size();
		for (const auto &[id, value] : state.at("copper").items()) {
			auto original = board->copper.originals.find(id);
			if (value.is_null() && original != board->copper.originals.end()) {
				const char *key = original->at("kind") == "via" ? "vias" : "segments";
				counts[key] = counts.at(key).get<size_t>() - 1;
			} else if (!value.is_null() && original == board->copper.originals.end()) {
				const char *key = value.at("kind") == "via" ? "vias" : "segments";
				counts[key] = counts.at(key).get<size_t>() + 1;
			}
		}
		return { { "boardId", key }, { "dirty", dirty() }, { "counts", counts }, { "stackup", base.at("stackup") },
			{ "partsEnabled", base.at("partsEnabled") }, { "routingEnabled", base.at("routingEnabled") }, { "units", "nm" },
			{ "zoneFillRequired", zones::pending(state.at("pours")) },
			{ "undo", cursor ? entries.at(cursor - 1).at("transaction") : Json(nullptr) },
			{ "redo", cursor < entries.size() ? entries.at(cursor).at("transaction") : Json(nullptr) } };
	}
	Json get(const Json &req) const {
		string target = req.at("target");
		Json items = Json::array(); int total = 0;
		for (const auto &fp : board->data.at("footprints")) {
			if (fp.at("id") != target && fp.at("ref") != target) continue;
			++total;
			if (items.size() < 100) items.push_back(views::footprint(materialize(fp, state.at("placements").at(fp.at("id").get<string>())), req.value("pads", false)));
		}
		Json groups = Json::object();
		if (total == 1) for (const auto &id : items.at(0).at("groups")) {
			const auto &g=board->data.at("groups").at(id.get<string>());
			auto out=views::fields(g,{"name","locked","supported","reason"});out["memberCount"]=g.at("members").size();out["membersTruncated"]=g.at("members").size()>20;
			out["members"]=Json::array();for (const auto &member:g.at("members")) {if(out["members"].size()==20)break;out["members"].push_back(member);}groups[id.get<string>()]=out;
		}
		return { { "boardId", key }, { "dirty", dirty() }, { "items", items }, { "total", total }, { "groups", groups } };
	}
	Json projected, projected_edges, projected_outline;
	Json project() {
		auto data = board->data;
		const auto &items = state.at("mechanical");
		if (items != data.at("mechanical")) {
			if (projected != items) {
				// Use the same KiCad primitives for live 2D/3D display and save.
				Patches patches;
				board->mechanics.render(patches, data.at("mechanical"), items, board->copper.insertion);
				auto result = Board(patches.apply(board->source)).data;
				require(result.at("mechanical") == items, "Mechanical preview failed round trip");
				projected_edges = result.at("preview3D").at("edges");
				projected_outline = result.at("outline");
				projected = items;
			}
			data["mechanical"] = items;
			data["preview3D"]["edges"] = projected_edges;
			data["outline"] = projected_outline;
		}
		for (auto &fp : data["footprints"]) {
			fp = materialize(fp, state.at("placements").at(fp.at("id").get<string>()));
		}
		geometry::footprint_edges(data);
		board->copper.inspect(data, state.at("copper"));
		data["zoneItems"] = state.at("pours");
		data["silk"] = state.at("silk");
		data["design"] = state.at("design");
		data["netRules"] = design::by_net(data);
		for (auto &name : board->legends.missing_layers(state.at("silk"), state.at("placements"))) {
			data["layers"].push_back(name);
		}
		data["gerberLayers"] = board->legends.gerbers(data.at("gerberLayers"), state.at("silk"), state.at("placements"));
		data["zones"] = state.at("pours").size();
		data["zoneFillRequired"] = zones::pending(state.at("pours"));
		data["internalDrcCoverage"] = drc::coverage(data);
		return data;
	}
	Json inspect(const Json &req) {
		if (req.value("since", -1) == revision() && req.value("dirty", !dirty()) == dirty()) {
			return { { "unchanged", true } };
		}
		if (req.value("brief", false)) return status();
		auto data = project();
		data["circuit"] = design::circuit(data);
		if (req.value("drawing", false)) data["drawing2D"] = geometry::drawing_paths(data);
		data["symbolLibrary"] = design::catalog(state.at("design"));
		data["netUsage"] = netlist::usage(*board, data);
		data["padCenters"] = routing::anchors(data.at("footprints"));
		data["dirty"] = dirty();
		data["history"] = history();
		data["boardId"] = key;
		return data;
	}
	Json candidate(const Json &changes) const {
		auto next = state;
		for (auto &c : changes) {
			write_change(next, c);
		}
		auto view = netlist::build(next, next.at("members"), next.at("netEdits"));
		auto data = view->data;
		for (auto &fp : data["footprints"]) {
			fp = materialize(fp, next.at("placements").at(fp.at("id").get<string>()));
		}
		view->copper.inspect(data, next.at("copper"));
		data["zoneItems"] = next.at("pours");
		data["zones"] = next.at("pours").size();
		data["zoneFillRequired"] = zones::pending(next.at("pours"));
		data["mechanical"] = next.at("mechanical");
		data["design"] = next.at("design");
		data["netRules"] = design::by_net(data);
		return data;
	}

	Json evaluate(Json plan) {
		require(plan.is_object() && plan.contains("baseRevision") && plan.contains("operations"), "plan needs baseRevision and operations", 2);
		require(plan.at("baseRevision") == revision(), "stale plan; inspect and replan", 4);
		require(plan.value("boardId", key) == key, "wrong board", 4);
		plan["boardId"] = key;
		auto id = plan.value("transaction", "");
		require(!id.empty() && id.size() <= 128, "missing or invalid transaction", 2);
		auto &ops = plan.at("operations");
		require(ops.is_array() && !ops.empty() && ops.size() <= 1000, "expected 1..1000 operations", 2);
		if (plan.contains("routing")) {
			ops = assist::resolve(*board, state, project(), ops, plan.at("routing"), plan.value("clearance", "0.2mm"));
			plan.erase("routing");
			plan.erase("clearance");
		}
		Json changes = Json::array();
		Json affected = Json::object();
		Json items = state.at("mechanical");
		Json members = state.at("members");
		std::set<string> refs;
		bool part_batch = false;
		auto design_data = state.at("design");
		auto sheets = design::records(design_data, "sheets");
		bool net_batch = std::any_of(ops.begin(), ops.end(), [](const Json &op) { return netlist::accepts(op.at("op")); });
		// Validate pad assignments against the projected membership. Removed
		// pads are unavailable, and new ones have their final UUIDs.
		bool importing = net_batch && std::any_of(ops.begin(), ops.end(), [](const Json &op) { return !netlist::accepts(op.at("op")); });
		Json wiring = Json::array();
		for (const auto &request : ops) {
			if (importing) {
				if (request.at("op") == "addNet" || request.at("op") == "assignPadNet") {
					wiring.push_back(request);
					continue;
				}
				require(request.at("op") == "addFootprint" || request.at("op") == "deleteFootprint" || request.at("op") == "setSheet" || request.at("op") == "setSchematic" || request.at("op") == "setValue" || request.at("op") == "setReference", "Unsupported schematic transaction", 2);
			} else if (net_batch) {
				changes = netlist::edit(*board, state, ops);
				design::follow_nets(changes, state.at("design").at("classes"));
				break;
			}
			if (request.at("op") == "setStackup") {
				require(ops.size() == 1 && request.size() == 3u + request.contains("foils") + request.contains("gaps"), "Edit one stack at a time", 2);
				const auto &current = board->data.at("stackup");
				require(current.at("editable") == true && board->copper.enabled, "Unsupported custom stack or copper geometry. Edit in KiCad.");
				auto stack = stackup::make(request);
				if (stack.at("layers").size() < board->copper.layers.size()) {
					auto root = Parser(current_bytes()).parse();
					for (auto &e : root.children) {
						if (e.at(0) != "setup" && e.at(0) != "layers") {
							stackup::check_removed(e, stack.at("layers"));
						}
					}
				}
				if (stack.at("layers") != current.at("layers") || stack.at("foils") != current.at("foils") || stack.at("gaps") != current.at("gaps")) {
					changes.push_back({ { "id", "stackup" }, { "op", "setStackup" }, { "ref", "Layer stack" }, { "beforeStack", state.at("stackup") }, { "afterStack", stack } });
				}
				continue;
			}
			auto targets = expand_arrangement(request, *board, state.at("placements"));
			require(affected.size() + targets.size() <= 1000, "at most 1000 targets per batch", 2);
			for (const auto &op : targets) {
				auto ref = op.at("op") == "setOutline" ? string("outline") : op.at("id").get<string>();
				require(!affected.contains(ref), "duplicate target", 2);
				affected[ref] = true;
				string kind = op.at("op");
				if (kind == "setSchematic") {
					require(ref == "project" && op.size() == 3, "Expected schematic project", 2);
					schematic::validate(op.at("project"));
					Json change = { { "op", kind }, { "id", ref }, { "ref", "Schematic" } };
					design::record(change, "schematic", design::records(design_data, "schematic").value(ref, Json(nullptr)), op.at("project"));
					if (change.contains("collection")) {
						auto positions = design_data.at("symbols");
						for (auto &[id, item] : op.at("project").at("instances").items()) {
							positions.erase(id);
						}
						if (positions != design_data.at("symbols")) {
							change["beforeSymbolPositions"] = design_data.at("symbols");
							change["afterSymbolPositions"] = positions;
						}
						changes.push_back(change);
					}
					continue;
				}
				if (kind == "setSheet" || kind == "deleteSheet" || kind == "defineSymbol" || kind == "setSymbol") {
					require(schematic::project(design_data).is_null() || kind == "defineSymbol", "Edit retained sheet bindings and hierarchy in the source, then Sync");
					Json change = { { "op", kind }, { "id", ref }, { "ref", ref } };
					if (kind == "setSymbol") {
						require(op.size() == 2u + op.contains("sheet") + op.contains("model"), "Expected sheet or model", 2);
						auto &fp = board->original(ref);
						change["ref"] = fp.at("ref");
						design::bind(change, op, design_data, sheets, fp);
					} else if (kind == "defineSymbol") {
						require(ops.size() == 1 && op.size() == 3 && !design::records(design_data, "models").contains(ref), "Choose a new project symbol name");
						design::validate_model(ref, op.at("definition"));
						design::record(change, "models", nullptr, op.at("definition"));
					} else {
						auto old = sheets.value(ref, Json(nullptr));
						if (kind == "deleteSheet") {
							require(ops.size() == 1 && op.size() == 2 && sheets.erase(ref) == 1, "Choose a single existing sheet");
							for (auto &b : design::records(design_data, "bindings")) {
								require(b.at("sheet") != ref, "Move symbols before removing their sheet");
							}
						} else {
							require(op.size() == 4 && (!importing || old.is_null()), "Expected sheet name and parent", 2);
							sheets[ref] = { { "name", op.at("name") }, { "parent", op.at("parent") } };
						}
						design::validate_sheets(sheets);
						design::record(change, "sheets", old, sheets.value(ref, Json(nullptr)));
					}
					if (change.contains("collection")) {
						changes.push_back(std::move(change));
					}
					continue;
				}
				auto &symbols = design_data.at("symbols");
				if (op.at("op") == "setNetClass" || op.at("op") == "deleteNetClass") {
					require(ops.size() == 1, "Edit one net class at a time", 2);
					auto &before = design_data.at("classes");
					auto after = design::edit_class(before, op, board->pours.nets);
					if (before != after) {
						changes.push_back({ { "op", op.at("op") }, { "id", ref }, { "ref", ref }, { "beforeClasses", before }, { "afterClasses", after } });
					}
					continue;
				}
				if (op.at("op") == "moveSymbol") {
					require(op.size() == 3 && op.contains("position") && valid_uuid(ref), "Expected symbol ID and position", 2);
					auto sheet = design::circuit(project());
					Json target = nullptr;
					for (auto &symbol : sheet.at("symbols")) {
						if (symbol.at("id") == ref) {
							target = symbol;
						}
					}
					require(!target.is_null(), "Unknown schematic instance");
					auto &fp = target;
					auto pos = Copper::point(op.at("position")), old = symbols.value(ref, Json(nullptr));
					if (pos != old) {
						changes.push_back({ { "op", "moveSymbol" }, { "id", ref }, { "ref", fp.at("ref") }, { "beforeSymbol", old }, { "afterSymbol", pos } });
					}
					continue;
				}
				if (silk::Store::accepts(op.at("op"))) {
					require(board->data.at("silkEnabled") == true, "Cannot edit silkscreen on grouped boards");
					auto change = silk::Store::edit(op, state, board->copper);
					if (change.at("beforeSilk") != change.at("afterSilk")) {
						changes.push_back(std::move(change));
					}
					continue;
				}
				require(!state.at("silk").contains(ref), "UUID belongs to silk");
				if (parts::accepts(op.at("op"))) {
					if (!part_batch) {
						for (auto &fp : board->data.at("footprints")) {
							refs.insert(parts::upper(fp.at("ref")));
						}
						part_batch = true;
					}
					if (op.contains("definition")) {
						require(op.at("op") == "addFootprint" && op.contains("model"), "Inline symbol requires a new footprint and model name", 2);
						string name = op.at("model");
						design::validate_model(name, op.at("definition"));
						auto old = design::records(design_data, "models").value(name, Json(nullptr));
						require(old.is_null() || old == op.at("definition"), "Project symbol version already differs");
						if (old.is_null()) {
							Json change = { { "id", name }, { "op", "defineSymbol" }, { "ref", name } };
							design::record(change, "models", nullptr, op.at("definition"));
							changes.push_back(change);
							design_data["models"][name] = op.at("definition");
						}
					}
					auto change = parts::edit(*board, state, op, refs);
					design::bind(change, op, design_data, sheets, change.at("afterFootprint"));
					if (op.contains("symbol") || (op.at("op") == "deleteFootprint" && symbols.contains(ref))) {
						change["beforeSymbol"] = symbols.value(ref, Json(nullptr));
						change["afterSymbol"] = op.contains("symbol") ? Copper::point(op.at("symbol")) : Json(nullptr);
					}
					if (change.at("op") == "deleteFootprint") {
						change["beforePose"] = state.at("placements").at(ref);
						for (auto &pad : change.at("beforeFootprint").at("pads")) {
							string key = pad.at("id");
							if (valid_uuid(key) && state.at("netEdits").contains(key)) {
								change["padEdits"][key] = state.at("netEdits").at(key);
							}
						}
					}
					parts::put(members, change, false);
					changes.push_back(std::move(change));
					continue;
				}
				if (mechanical::Store::accepts(op.at("op"))) {
					changes.push_back(board->mechanics.edit(op, items));
					continue;
				}
				if (zones::Store::accepts(op.at("op"))) {
					changes.push_back(board->pours.edit(op, state.at("pours"), board->copper, state.at("copper")));
					continue;
				}
				if (Copper::accepts(op.at("op"))) {
					require(!state.at("pours").contains(ref), "UUID already used by zone");
					auto change = board->copper.change(op, state.at("copper"));
					if (change.at("beforeCopper") != change.at("afterCopper")) {
						changes.push_back(std::move(change));
					}
					continue;
				}
				auto &fp = board->original(ref);
				const auto &before = state.at("placements").at(ref);
				Json after;
				if (op.at("op") == "setValue" || op.at("op") == "setReference") {
					string field = op.at("op") == "setValue" ? "value" : "ref", property = field == "value" ? "Value" : "Reference";
					require(op.size() == 3u + (field == "ref" && op.contains("value")) && op.contains(field), "Expected part text", 2);
					string value = op.at(field);
					if (field == "ref") {
						parts::check_ref(value);
						auto snapshot = project();
						for (auto &part : snapshot.at("footprints")) {
							require(part.at("id") == ref || parts::upper(part.at("ref")) != parts::upper(value), "Duplicate reference");
						}
					}
					require(!before.at("locked").get<bool>() && fp.at("capabilities").at("move").at("supported") == true, "Cannot edit locked or unsupported part");
					require(value.size() <= 512 && std::none_of(value.begin(), value.end(), [](unsigned char c) { return c < 32; }), "Invalid part value");
					const auto &children = board->footprints.at(ref).children;
					require(std::count_if(children.begin(), children.end(), [&](auto &e) { return e.at(0) == "property" && e.at(1) == property; }) == 1, "Expected a single Value property");
					after = before;
					if (fp.at(field) == value) {
						after.erase(field);
					} else {
						after[field] = value;
					}
					if (field == "ref" && op.contains("value")) {
						string text = op.at("value");
						require(text.size() <= 512 && std::none_of(text.begin(), text.end(), [](unsigned char c) { return c < 32; }), "Invalid value");
						if (fp.at("value") == text) {
							after.erase("value");
						} else {
							after["value"] = text;
						}
					}
				} else if (op.at("op") == "setModel") {
					require(op.size() == 3 && op.contains("path"), "Expected a footprint ID and STEP path", 2);
					require(fp.at("capabilities").at("move").at("supported") == true && before.at("locked") == false, "Locked or unsupported part");
					auto models = fp.value("models", Json::array());
					require(models.empty() || (models.size() == 1 && models[0].at("hidden") == false), "Edit multi-model or hidden assignments in KiCad");
					string path = op.at("path"), ext = path.substr(path.find_last_of('.') + 1);
					std::transform(ext.begin(), ext.end(), ext.begin(), [](unsigned char c) { return std::tolower(c); });
					require(path.empty() || ((ext == "stp" || ext == "step") && path.find('.') != string::npos && path.size() <= 2048 && std::none_of(path.begin(), path.end(), [](unsigned char c) { return c < 32; })), "Expected a STEP file or empty path", 2);
					after = before;
					if (path == (models.empty() ? string() : models[0].at("path").get<string>())) {
						after.erase("modelPath");
					} else {
						after["modelPath"] = path;
					}
				} else if (op.at("op") == "moveReference") {
					require(op.size() == 3 && op.contains("local"), "Expected footprint ID and local position", 2);
					auto part = materialize(fp, before);
					require(part.at("movable") == true && part.contains("reference") && part.at("reference").at("visible") == true, "Locked or unavailable silkscreen reference");
					auto local = Copper::point(op.at("local"));
					if (local == part.at("reference").at("local")) {
						continue;
					}
					after = before;
					after["referenceLocal"] = local;
					auto base = after;
					base.erase("referenceLocal");
					if (materialize(fp, base).at("reference").at("local") == local) {
						after = base;
					}
				} else {
					after = transform_pose(op, before, state.at("placements"), fp);
				}
				if (before == after) {
					continue;
				}
				changes.push_back({ { "op", request.at("op") }, { "id", ref }, { "ref", fp.at("ref") },
						{ "before", before.at("position") }, { "after", after.at("position") }, { "beforePose", before }, { "afterPose", after } });
				if (op.at("op") == "moveReference") {
					changes.back()["beforeLocal"] = materialize(fp, before).at("reference").at("local");
					changes.back()["afterLocal"] = materialize(fp, after).at("reference").at("local");
				}
			}
		}
		require(!changes.empty(), "empty transaction", 2);
		board->group_store.check(changes,affected,state.at("placements"));
		std::unique_ptr<Board> projected_parts;
		if (part_batch) {
			projected_parts = netlist::build(state, members, state.at("netEdits"));
			const auto &uuids = projected_parts->copper.uuids;
			for (auto &[key, count] : uuids) {
				if (board->copper.uuids.contains(key) && count <= board->copper.uuids.at(key)) {
					continue;
				}
				require(count == 1 && !state.at("silk").contains(key) && !state.at("copper").contains(key) && !state.at("pours").contains(key), "Part or pad UUID collision");
				require(!affected.contains(key) || members.contains(key), "Part UUID conflicts with another target");
			}
		}
		const Board &result = projected_parts ? *projected_parts : *board;
		if (importing) {
			auto nets = netlist::edit(result, state, wiring);
			changes.insert(changes.end(), nets.begin(), nets.end());
		}
		if (items != state.at("mechanical")) {
			mechanical::validate(items);
		}
		if (!items.empty() && board->mechanics.enabled) {
			std::set<string> ids;
			auto claim = [&](string key, bool original) {
				if (key.empty()) {
					return;
				}
				require(ids.insert(key).second && (original || !result.copper.uuids.contains(key)) &&
								!state.at("silk").contains(key) && !state.at("copper").contains(key) && !state.at("pours").contains(key),
						"Mechanical UUID already used");
			};
			for (auto &[id, item] : items.items()) {
				if (id == "outline") {
					for (auto &key : item.at("ids")) {
						bool original = false;
						if (board->data.at("mechanical").contains(id)) {
							const auto &old = board->data.at("mechanical").at(id).at("ids");
							original = std::find(old.begin(), old.end(), key) != old.end();
						}
						claim(key, original);
					}
				} else {
					bool original = board->data.at("mechanical").contains(id);
					claim(id, original);
					if (item.at("kind") == "hole") {
						claim(mechanical::sibling(id, 1), original);
					}
				}
			}
			for (auto &c : changes) {
				require(c.contains("afterMechanical") || !ids.contains(c.at("id").get<string>()), "UUID belongs to a mechanical item");
			}
		}
		Json checks = net_batch ? Json::array({ "id", "netNames", "netReferences", "padEligibility" }) : Json::array({ "id", "lock", "supportedSubset", "coordinateRange" });
		if (importing) {
			checks.push_back("lock");
			checks.push_back("supportedSubset");
			checks.push_back("coordinateRange");
		}
		string placement_mode = plan.value("placementRouting", "fixed");
		require(placement_mode == "fixed" || placement_mode == "repair", "Choose placementRouting fixed or repair", 2);
		bool placement_changed = std::any_of(changes.begin(), changes.end(), placement_routing::changed_pose);
		Json connection_impact = nullptr;
		if (placement_changed && placement_mode == "repair") {
			require(std::none_of(changes.begin(), changes.end(), [](const Json &c) { return c.contains("afterCopper"); }), "Separate explicit copper edits from placement repair", 2);
			auto data = candidate(changes);
			auto impact = placement_routing::impact(project(), data, changes);
			double minimum = nm(plan.value("repairClearance", "0.2mm"), true);
			require(minimum > 0 && minimum <= 2147483647, "Invalid repair clearance", 2);
			auto extra = placement_routing::repair(result, state, data, impact, minimum);
			changes.insert(changes.end(), extra.begin(), extra.end());
			require(changes.size() <= 1000, "Placement repair exceeds 1000 changes");
			checks.push_back("localReconnect");
		}
		if (std::any_of(changes.begin(), changes.end(), [](const Json &c) { return c.contains("afterCopper"); })) {
			routing::check(result, state, changes);
			checks.push_back("copperDimensions");
			checks.push_back("differentNetContact");
		}
		// A single change can affect other pours, even on the opposite side
		// through a via. Invalidate them in the same undoable transaction.
		if (std::any_of(changes.begin(), changes.end(), [](const Json &c) {
				static const std::set<string> keep_fills = { "setSchematic", "moveSymbol", "setReference", "setValue", "setNetClass", "deleteNetClass", "moveReference", "setModel", "lock", "unlock", "addNet", "renameNet", "deleteNet" };
				return !(c.contains("collection") && !c.contains("afterFootprint")) && !c.contains("afterSilk") && !keep_fills.contains(c.at("op").get_ref<const string &>());
			})) {
			for (auto &[id, item] : state.at("pours").items()) {
				if (!affected.contains(id) && item.at("editable") == true && item.at("filled") == true) {
					auto cleared = item;
					zones::invalidate(cleared);
					changes.push_back(zones::change(item, cleared, "invalidateZone"));
					if (std::find(checks.begin(), checks.end(), "zoneFillInvalidated") == checks.end()) {
						checks.push_back("zoneFillInvalidated");
					}
				}
			}
		}
		if (placement_changed) {
			connection_impact = placement_routing::impact(project(), candidate(changes), changes);
			connection_impact["mode"] = placement_mode;
			if (placement_mode == "repair") {
				require(connection_impact.at("complete") == true, "Could not verify repaired connections");
				if (connection_impact.contains("netAnalysis") && connection_impact.at("netAnalysis").at("complete") == true) {
					for (auto &net : connection_impact.at("netAnalysis").at("nets")) {
						require(net.at("afterIslands") <= net.at("beforeIslands"), "Local repair left a net disconnected");
					}
				}
			}
		}
		return { { "plan", plan }, { "changes", changes }, { "warnings", placement_warnings(result, state.at("placements"), changes) }, { "connections", connection_impact }, { "checks", checks }, { "fullDrc", false } };
	}
	void commit(const string &id, const Json &changes, const Json &plan) {
		auto next = state;
		auto &entries = next["history"];
		auto cursor = next.at("cursor").get<size_t>();
		entries.erase(entries.begin() + cursor, entries.end());
		for (auto &c : changes) {
			write_change(next, c);
		}
		entries.push_back({ { "transaction", id }, { "changes", changes } });
		next["cursor"] = cursor + 1;
		next["revision"] = revision() + 1;
		if (!plan.is_null()) {
			next["applied"][id] = { { "plan", plan }, { "revision", revision() + 1 } };
		}
		publish(std::move(next));
	}

	// Group a background fill with the exact GUI edit which invalidated it.
	// Preserve each zone's original before-image for single-step undo.
	void complete_edit(const string &tx, const Json &changes) {
		auto &history = state.at("history");
		require(!history.empty() && state.at("cursor") == history.size() && history.back().at("transaction") == tx &&
						state.at("applied").contains(tx) && state.at("applied").at(tx).at("revision") == revision(),
				"Edit changed during automatic refill", 4);
		Json next = state;
		auto &previous = next["history"].back()["changes"];
		for (const auto &c : changes) {
			auto found = std::find_if(previous.begin(), previous.end(), [&](const Json &p) {
				return p.contains("afterZone") && p.at("id") == c.at("id");
			});
			if (found == previous.end()) {
				previous.push_back(c);
			} else {
				found->at("afterZone") = c.at("afterZone");
			}
			write_change(next, c);
		}
		next["revision"] = revision() + 1;
		publish(std::move(next));
	}

	Json refill(const Json &req) {
		require(req.at("revision") == revision() && req.at("boardId") == key, "Board changed during refill", 4);
		require(board->pours.enabled && !state.at("pours").empty(), "No editable zones");
		require(load(path) == saved_bytes(), "Board modified externally", 4);
		const auto &bytes = req.at("source").get_ref<const string &>();
		auto root = Parser(bytes).parse();
		std::set<string> seen;
		Json changes = Json::array();
		size_t polygons = 0;
		for (auto &e : root.children) {
			if (e.at(0) != "zone") {
				continue;
			}
			auto id = e.value("uuid");
			require(state.at("pours").contains(id) && seen.insert(id).second, "KiCad changed zone IDs");
			auto &before = state.at("pours").at(id);
			require(e.value("layer") == before.at("layer").get<string>() && e.value("net_name") == board->pours.nets.at(before.at("net").get<string>()) &&
					e.value("fill") == "yes", "KiCad could not refill the requested zone");
			auto after = before;
			after["filled"] = true;
			after["fills"] = zones::fills(e, e.value("layer"));
			polygons += after.at("fills").size();
			if (before != after) {
				changes.push_back(zones::change(before, after, "refillZone"));
			}
		}
		require(seen.size() == state.at("pours").size(), "KiCad omitted a zone");
		if (!changes.empty()) {
			if (req.contains("autoTransaction") && !req.at("autoTransaction").is_null()) {
				complete_edit(req.at("autoTransaction"), changes);
			} else {
				commit(req.at("transaction"), changes, nullptr);
			}
		}
		return { { "zones", seen.size() }, { "polygons", polygons }, { "changed", changes.size() }, { "dirty", dirty() } };
	}
	string validated_bytes() {
		auto bytes = current_bytes();
		auto check = Board(bytes).data;
		auto current = project();
		geometry::footprint_edges(check);
		geometry::verify_and_strip(current, check);
		for (auto field : { "footprints", "segments", "vias", "nets", "layers", "outline", "preview3D", "zoneItems", "mechanical", "silk", "design" }) {
			require(check.at(field) == current.at(field), string("round trip failed: ") + field);
		}
		return bytes;
	}
	Json run(const Json &req) {
		const string command = req.at("command");
		if (command == "status" || command == "get") {
			require(!req.contains("revision") || req.at("revision") == revision(), "stale revision", 4);
			return command == "status" ? status() : get(req);
		}
		if (command == "commitRefill") {
			return refill(req);
		}
		if (command == "snapshot") {
			require(!req.contains("revision") || req.at("revision") == revision(), "stale snapshot request", 4);
			require(load(path) == saved_bytes(), "board modified externally", 4);
			Json snap = { { "gerberLayers", board->legends.gerbers(board->data.at("gerberLayers"), state.at("silk"), state.at("placements")) }, { "zones", state.at("pours").size() },
				{ "zonesEnabled", board->pours.enabled }, { "zoneFillRequired", zones::pending(state.at("pours")) },
				{ "source", current_bytes() }, { "boardId", key }, { "dirty", dirty() } };
			if (req.value("circuit", false)) {
				snap["circuit"] = design::circuit(project());
			}
			return snap;
		}
		if (command == "guides") {
			require(req.at("revision") == revision(), "stale routing preview", 4);
			if (guide_revision != revision()) {
				auto data = project();
				require(!data.at("zoneFillRequired").get<bool>(), "Refill zones before routing previews");
				guide_rules = data.at("netRules");
				guide_shapes = drc::shapes(data, true);
				guide_revision = revision();
			}
			return req.contains("draft") ? guides::clearance(guide_shapes, req, guide_rules, board->copper.layers) : guides::ratsnest(guide_shapes, req);
		}
		if (command == "inspect") {
			return inspect(req);
		}
		if (command == "erc" || command == "schematic") {
			auto sheet = design::circuit(project());
			if (command == "schematic" && (req.value("brief", false) || req.contains("filter") || req.contains("sheet") || req.contains("limit"))) {
				string filter = req.value("filter", ""); int offset = req.value("offset", 0), limit = req.value("limit", 100);
				require(offset >= 0 && limit > 0 && limit <= 1000, "invalid page", 2);
				Json items = Json::array(); int total = 0;
				for (const auto &item : sheet.at("symbols")) {
					if (req.contains("sheet") && item.at("sheet") != req.at("sheet")) continue;
					if ((item.at("ref").get<string>() + " " + item.at("id").get<string>() + " " + item.at("value").get<string>()).find(filter) == string::npos) continue;
					if (total++ >= offset && int(items.size()) < limit) items.push_back(req.value("brief", false) ? views::row(item, "symbols") : item);
				}
				auto out = views::page(items,total,offset,limit); out["boardId"] = key; out["dirty"] = dirty(); out["findings"] = sheet.at("findings"); out["sheets"] = sheet.at("sheets");
				return out;
			}
			if (command == "erc") {
				for (auto key : { "symbols", "project", "definitions", "artwork" }) {
					sheet.erase(key);
				}
			}
			return sheet;
		}
		if (command == "history") {
			return history();
		}
		if (command == "query") {
			string type = req.value("type", "footprints");
			if (type == "zones") {
				type = "zoneItems";
			}
			require(type == "footprints" || type == "nets" || type == "pads" || type == "segments" || type == "vias" || type == "zoneItems" || type == "silk" || type == "mechanical" || type == "arcs", "expected footprints, pads, nets, segments, arcs, vias, zones, mechanical or silk", 2);
			if (req.value("brief",false) && (type=="footprints" || type=="pads")) {
				int offset=req.value("offset",0),limit=req.value("limit",100),total=0;string filter=req.value("filter","");Json items=Json::array();
				require(offset>=0 && limit>0 && limit<=1000,"invalid page",2);
				for (const auto &source:board->data.at("footprints")) {
					const auto &pose=state.at("placements").at(source.at("id").get<string>());
					if (type=="footprints") {
						auto candidate=views::fields(source,{"id","ref","name","value","package","layer"});candidate["layer"]=pose.at("layer");
						if (views::matches(candidate,type,filter) && total++>=offset && int(items.size())<limit) items.push_back(views::footprint(materialize(source,pose)));
					} else {
						auto fp=materialize(source,pose);
						for (auto &pad:fp["pads"]) {
							pad["ref"]=fp.at("ref");pad["footprint"]=fp.at("id");string net=pad.at("net");pad["name"]=board->pours.nets.contains(net) ? board->pours.nets.at(net) : "";
							if(views::matches(pad,type,filter) && total++>=offset && int(items.size())<limit)items.push_back(views::row(pad,type));
						}
					}
				}
				auto out=views::page(items,total,offset,limit);out["boardId"]=key;out["dirty"]=dirty();return out;
			}
			auto data = project();
			Json all;
			if (type == "pads") {
				all = Json::array();
				for (auto &fp : data.at("footprints")) {
					for (auto &pad : fp.at("pads")) {
						pad["ref"] = fp.at("ref");
						pad["footprint"] = fp.at("id");
						string code = pad.at("net");
						pad["name"] = board->pours.nets.contains(code) ? board->pours.nets.at(code) : "";
						all.push_back(std::move(pad));
					}
				}
			} else {
				if (type == "nets") {
					data["netUsage"] = netlist::usage(*board, data);
				}
				all = type == "arcs" ? data.at("preview3D").at("arcs") : std::move(data.at(type));
				if (type == "nets") {
					for (auto &n : all) {
						n["usage"] = data.at("netUsage").at(n.at("id").get<string>());
					}
				}
			}
			string filter = req.value("filter", "");
			int offset = req.value("offset", 0), limit = req.value("limit", 100);
			require(offset >= 0 && limit > 0 && limit <= 1000, "invalid page", 2);
			int total = 0;
			Json items = Json::array();
			for (auto &fp : all) {
				if (!views::matches(fp,type,filter)) {
					continue;
				}
				if (total++ >= offset && int(items.size()) < limit) {
					items.push_back(fp);
				}
			}
			if (req.value("brief", false)) {
				for (auto &item : items) item = views::row(item, type);
				auto out = views::page(items,total,offset,limit); out["boardId"] = key; out["dirty"] = dirty(); return out;
			}
			Json out = { { "total", total }, { "items", items } };
			if (req.value("viewMeta",false)) {out["boardId"]=key;out["dirty"]=dirty();}
			return out;
		}
		if (command == "plan" || command == "diff") {
			return evaluate(req.at("plan"));
		}
		if (command == "apply") {
			const auto &plan = req.at("plan");
			require(plan.value("boardId", "") == key, "plan belongs to another board", 4);
			string id = plan.at("transaction");
			if (state.at("applied").contains(id)) {
				const auto &previous = state.at("applied").at(id);
				require(previous.at("plan") == plan, "transaction ID reused with different content", 4);
				return { { "duplicate", true }, { "appliedRevision", previous.at("revision") } };
			}
			auto diff = evaluate(plan);
			commit(id, diff.at("changes"), plan);
			return diff;
		}
		require(req.at("revision") == revision(), "stale revision", 4);
		if (command == "undo" || command == "redo") {
			auto target = req.at("transaction").get<string>();
			int cursor = state.at("cursor");
			bool undo = command == "undo";
			size_t index = undo ? cursor - 1 : cursor;
			const auto &entries = state.at("history");
			require(index < entries.size() && entries[index].at("transaction") == target, "transaction is not the current history target", 4);
			auto next = state;
			const auto &changes = entries[index].at("changes");
			for (auto &c : changes) {
				write_change(next, c, undo);
			}
			next["cursor"] = cursor + (undo ? -1 : 1);
			next["revision"] = revision() + 1;
			publish(std::move(next));
			return history();
		}
		if (command == "save") {
			auto expected = saved_bytes();
			require(load(path) == expected, "external file modification; save refused", 4);
			if (dirty()) {
				auto bytes = validated_bytes();
				replace_file(path, bytes, &expected);
				auto next = state;
				mark_saved(next);
				publish(std::move(next));
			}
			return { { "saved", true } };
		}
		throw Error(2, "unknown command");
	}
};

Json respond(Json result, int code, const string &message, const Session *session) {
	Json errors = Json::array();
	if (code) {
		errors.push_back({ { "code", code }, { "message", message } });
	}
	return { { "apiVersion", "1" }, { "ok", !code }, { "revision", session ? Json(session->revision()) : Json(nullptr) },
		{ "data", result }, { "errors", errors } };
}

Json dispatch(const Json &req) {
	static std::map<string, std::unique_ptr<Session>> sessions;
	Session *session = nullptr;
	try {
		require(req.at("apiVersion") == "1", "incompatible API", 2);
		string command = req.at("command");
		if (command == "encodeSchematic") {
			return respond(schematic::encode(req.at("project"), req.at("symbols")), 0, "", nullptr);
		}
		if (command == "renameSymbol") {
			string source = req.at("source"), name = req.at("name");
			auto root = Parser(source).parse("symbol");
			string stem = name.substr(name.find_last_of(':') + 1);
			Patches patch;
			patch.set(root.atoms.at(1), zones::quote(name));
			for (auto &e : root.children) {
				if (e.at(0) == "symbol") {
					auto [u, style] = schematic::unit(e.at(1));
					patch.set(e.atoms.at(1), zones::quote(stem + "_" + std::to_string(u) + "_" + std::to_string(style)));
				}
			}
			return respond(patch.apply(source), 0, "", nullptr);
		}
		if (command == "readSchematic") {
			return respond(schematic::read(req.at("source")), 0, "", nullptr);
		}
		if (command == "symbols") {
			auto data = design::read_library(req.value("source", ""));
			if (req.value("brief",false) || req.contains("limit")) {
				int offset=req.value("offset",0), limit=req.value("limit",100), total=0;
				require(offset>=0 && limit>0 && limit<=1000,"invalid page",2);
				Json items=Json::array(); string filter=req.value("filter","");
				for (const auto &[key,model] : data.at("models").items()) {
					if (key.find(filter)==string::npos) continue;
					if (total++>=offset && int(items.size())<limit) items.push_back(req.value("brief",false) ? Json{{"key",key},{"prefix",model.at("prefix")},{"pinCount",model.at("pins").size()}} : Json{{"key",key},{"definition",model}});
				}
				auto page=views::page(items,total,offset,limit);page["skipped"]=data.value("skipped",Json(0));data=std::move(page);
			}
			return respond(data, 0, "", nullptr);
		}
		if (command == "previewFootprint" && req.value("checkCopper", false)) {
			return respond(parts::checked_preview(req), 0, "", nullptr);
		}
		if (command=="previewFootprint")return respond({{"footprint",parts::preview(req)}},0,"",nullptr);
		if (command == "createStack") {
			auto &source = req.at("source").get_ref<const string &>();
			Patches edits;
			stackup::patch(edits, Parser(source).parse(), stackup::make(req));
			return respond({ { "source", edits.apply(source) } }, 0, "", nullptr);
		}
		if (command == "sheetFiles") {
			auto root = Parser(req.at("source").get_ref<const string &>()).parse("kicad_sch");
			Json files = Json::array();
			for (auto &sheet : root.children) {
				if (sheet.at(0) != "sheet") {
					continue;
				}
				string name;
				for (auto &field : sheet.children) {
					if (field.at(0) == "property" && parts::upper(field.at(1)) == "SHEETFILE") {
						name = field.at(2);
					}
				}
				require(!name.empty(), "Missing child sheet filename");
				files.push_back(name);
			}
			return respond(files, 0, "", nullptr);
		}
		if (command == "drcInternal") {
			auto board = Board(req.at("source").get<string>());
			try {
				return respond(drc::check(board, nm(req.at("clearance").get<string>(), true)), 0, "", nullptr);
			} catch (const Error &e) {
				if (e.code != 5) {
					throw;
				}
				auto untested = drc::coverage(board.data);
				untested["complete"] = false;
				untested["reason"] = e.what();
				return respond({ { "coverage", untested } }, e.code, e.what(), nullptr);
			}
		}
		if (command == "schema" || command == "doctor") {
			Json caps = { { "core", "0.0.1.0" }, { "geometry", { { "version", 1 }, { "toleranceNm", "250" }, { "frames", "pad/footprint local; absolute pad angles" } } }, { "footprintCapabilities", { "read", "render", "move", "rotate", "flip", "internalDrc", "kicadDrc", "save" } }, { "footprintGroups", "rigid complete membership; move/rotate/flip/lock/unlock by group UUID" }, { "placementRouting", { "fixed", "repair" } }, { "queryTypes", { "footprints", "pads", "nets", "segments", "arcs", "vias", "zones", "mechanical", "silk" } }, { "copperChecks", "shared profiles, arc tracks, drill obstacles and filled zones; see coverage" }, { "routingGuides", true }, { "preview3D", "board geometry and simplified packages" }, { "drcEngines", { "internal", "kicad" } }, { "format", "20241229" }, { "units", "nm" }, { "coordinateEncoding", "decimal string" },
				{ "commands", { "new", "library", "symbols", "inspect", "status", "get", "erc", "schematic", "sync", "query", "history", "refill", "drc", "export", "plan", "diff", "apply", "undo", "redo", "save", "recover", "models", "plots" } },
				{ "schematicDocument", 1 }, { "operations", { "setSchematic", "setReference", "setStackup", "setSheet", "deleteSheet", "setSymbol", "defineSymbol", "moveSymbol", "setValue", "setNetClass", "deleteNetClass", "addNet", "renameNet", "deleteNet", "assignPadNet", "addFootprint", "replaceFootprint", "duplicateFootprint", "deleteFootprint", "move", "rotate", "flip", "lock", "unlock", "align", "distribute", "translate", "addTrack", "updateTrack", "deleteTrack", "addVia", "updateVia", "deleteVia", "addZone", "updateZone", "deleteZone", "setOutline", "addHole", "updateHole", "deleteHole", "addCutout", "updateCutout", "deleteCutout", "addSilk", "updateSilk", "deleteSilk", "moveReference", "setModel" } }, { "rotation", "degrees CCW, 0.000001 precision" }, { "flipAxis", "vertical" }, { "routing", "2/4/6/8 copper layers, straight segments, through vias, avoid and shove" }, { "maxBatch", 1000 }, { "warnings", { "padBoundsOverlap" } }, { "fullDrc", false }, { "exports", true }, { "exportFormats", { "gerber", "drill", "step", "bom", "pos", "schematic" } }, { "stepBoardOnly", true }, { "stepModels", true }, { "alignedDimensions", true }, { "plotReview", true } };
			caps["drawing2D"] = { { "version", 1 }, { "toleranceNm", "250" }, { "paths", "tessellated board edges and copper arcs" } };
			caps["commandViews"] = 1;
			return respond(caps, 0, "", nullptr);
		}
		string key = req.at("session");
		if (command == "recover") {
			// Read a separate snapshot. Never replace the editing session on a conflict.
			Session copy(req.at("board"), key, true, req.value("previous", false));
			auto bytes = copy.validated_bytes();
			return respond({ { "source", bytes }, { "dirty", copy.dirty() } }, 0, "", &copy);
		}
		auto &ptr = sessions[key];
		if (!ptr) {
			ptr = std::make_unique<Session>(req.at("board").get<string>(), key);
		}
		session = ptr.get();
		auto data = session->run(req);
		return respond(data, 0, "", session);
	} catch (const Error &e) {
		return respond(nullptr, e.code, e.what(), session);
	} catch (const Json::exception &e) {
		return respond(nullptr, 2, e.what(), session);
	} catch (const std::exception &e) {
		return respond(nullptr, 1, e.what(), session);
	}
}
} //namespace pcb
int main() {
	std::string line;
	while (std::getline(std::cin, line)) {
		try {
			std::cout << pcb::dispatch(pcb::Json::parse(line)).dump() << std::endl;
		} catch (const std::exception &e) {
			std::cout << pcb::respond(nullptr, 2, e.what(), nullptr).dump() << std::endl;
		}
	}
}
