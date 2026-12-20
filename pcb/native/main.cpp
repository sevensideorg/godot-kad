#include "guides.hpp"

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
	Session(const string &file, const string &id) :
			path(std::u8string(file.begin(), file.end())), checkpoint(id + ".json"), key(id) {
		require(id.size() == 64 && id.find_first_not_of("0123456789abcdef") == string::npos, "bad session ID", 2);
		require(fs::is_regular_file(path) && fs::hard_link_count(path) == 1, "board must be a regular file without hard links");
		auto raw = load(path);
		if (fs::exists(checkpoint)) {
			state = Json::parse(load(checkpoint));
			board = std::make_unique<Board>(state.at("original").get<string>());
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
			if (raw != board->render(state.at("saved"), state.at("savedCopper"))) {
				require(raw == board->render(state.at("placements"), state.at("copper")), "board changed outside recovered session", 4);
				state["saved"] = state.at("placements");
				state["savedCopper"] = state.at("copper");
			}
		} else {
			board = std::make_unique<Board>(raw);
			Json initial = Json::object();
			for (auto &fp : board->data["footprints"]) {
				initial[fp["id"].get<string>()] = pose(fp);
			}
			state = { { "revision", 0 }, { "original", raw }, { "saved", initial }, { "placements", initial },
				{ "copper", Json::object() }, { "savedCopper", Json::object() }, { "history", Json::array() }, { "cursor", 0 }, { "applied", Json::object() } };
		}
	}
	int revision() const { return state.at("revision").get<int>(); }
	bool dirty() const { return state.at("saved") != state.at("placements") || state.at("copper") != state.at("savedCopper"); }

	void write_change(Json &next, const Json &c, bool undo = false) const {
		string id = c.at("id");
		if (c.contains("afterCopper")) {
			board->copper.put(next["copper"], id, c.at(undo ? "beforeCopper" : "afterCopper"));
		} else {
			next["placements"][id] = c.at(undo ? "beforePose" : "afterPose");
		}
	}

	void publish(Json next) {
		const auto bytes = next.dump();
		require(bytes.size() <= 128 * 1024 * 1024, "checkpoint size limit");
		replace_file(checkpoint, bytes);
		state = std::move(next);
	}
	Json history() const {
		auto cursor = state.at("cursor").get<size_t>();
		auto &entries = state.at("history");
		return { { "cursor", cursor }, { "transactions", entries },
			{ "undo", cursor > 0 ? entries.at(cursor - 1).at("transaction") : Json(nullptr) },
			{ "redo", cursor < entries.size() ? entries.at(cursor).at("transaction") : Json(nullptr) } };
	}
	Json inspect(const Json &req) {
		if (req.value("since", -1) == revision() && req.value("dirty", !dirty()) == dirty()) {
			return { { "unchanged", true } };
		}
		auto data = board->data;
		for (auto &fp : data["footprints"]) {
			fp = materialize(fp, state.at("placements").at(fp.at("id").get<string>()));
		}
		board->copper.inspect(data, state.at("copper"));
		data["padCenters"] = routing::anchors(data.at("footprints"));
		data["dirty"] = dirty();
		data["history"] = history();
		data["boardId"] = key;
		return data;
	}
	Json evaluate(Json plan) {
		require(plan.is_object() && plan.contains("baseRevision") && plan.contains("operations"), "plan needs baseRevision and operations", 2);
		require(plan.at("baseRevision") == revision(), "stale plan; inspect and replan", 4);
		require(plan.value("boardId", key) == key, "wrong board", 4);
		plan["boardId"] = key;
		auto id = plan.value("transaction", "");
		require(!id.empty() && id.size() <= 128, "missing or invalid transaction", 2);
		const auto &ops = plan.at("operations");
		require(ops.is_array() && !ops.empty() && ops.size() <= 1000, "expected 1..1000 operations", 2);
		Json changes = Json::array();
		Json affected = Json::object();
		for (const auto &request : ops) {
			auto targets = expand_arrangement(request, *board, state.at("placements"));
			require(affected.size() + targets.size() <= 1000, "at most 1000 targets per batch", 2);
			for (const auto &op : targets) {
				auto ref = op.at("id").get<string>();
				require(!affected.contains(ref), "duplicate target", 2);
				affected[ref] = true;
				if (Copper::accepts(op.at("op"))) {
					auto change = board->copper.change(op, state.at("copper"));
					if (change.at("beforeCopper") != change.at("afterCopper")) {
						changes.push_back(std::move(change));
					}
					continue;
				}
				auto &fp = board->original(ref);
				const auto &before = state.at("placements").at(ref);
				Json after = transform_pose(op, before, state.at("placements"), fp);
				if (before == after) {
					continue;
				}
				changes.push_back({ { "op", request.at("op") }, { "id", ref }, { "ref", fp.at("ref") },
						{ "before", before.at("position") }, { "after", after.at("position") }, { "beforePose", before }, { "afterPose", after } });
			}
		}
		require(!changes.empty(), "empty transaction", 2);
		Json checks = { "id", "lock", "supportedSubset", "coordinateRange" };
		if (std::any_of(changes.begin(), changes.end(), [](const Json &c) { return c.contains("afterCopper"); })) {
			routing::check(*board, state, changes);
			checks.push_back("copperDimensions");
			checks.push_back("differentNetContact");
		}
		return { { "plan", plan }, { "changes", changes }, { "warnings", placement_warnings(*board, state.at("placements"), changes) }, { "checks", checks }, { "fullDrc", false } };
	}
	Json run(const Json &req) {
		const string command = req.at("command");
		if (command == "snapshot") {
			require(!req.contains("revision") || req.at("revision") == revision(), "stale snapshot request", 4);
			require(load(path) == board->render(state.at("saved"), state.at("savedCopper")), "board modified externally", 4);
			return { { "gerberLayers", board->data.at("gerberLayers") }, { "zones", board->data.at("zones") },
				{ "source", board->render(state.at("placements"), state.at("copper")) }, { "boardId", key }, { "dirty", dirty() } };
		}
		if (command == "guides") {
			require(req.at("revision") == revision(), "stale routing preview", 4);
			if (guide_revision != revision()) {
				guide_shapes = drc::shapes(inspect(Json::object()));
				guide_revision = revision();
			}
			return req.contains("draft") ? guides::clearance(guide_shapes, req) : guides::ratsnest(guide_shapes, req);
		}
		if (command == "inspect") {
			return inspect(req);
		}
		if (command == "history") {
			return history();
		}
		if (command == "query") {
			string type = req.value("type", "footprints");
			require(type == "footprints" || type == "segments" || type == "vias", "expected footprints, segments or vias", 2);
			auto all = inspect(Json::object()).at(type);
			string filter = req.value("filter", "");
			int offset = req.value("offset", 0), limit = req.value("limit", 100);
			require(offset >= 0 && limit > 0 && limit <= 1000, "invalid page", 2);
			int total = 0;
			Json items = Json::array();
			for (auto &fp : all) {
				if ((fp.value("ref", "") + " " + fp.value("value", "") + " " + fp.value("net", "") + " " + fp.value("layer", "") + " " + fp.at("id").get<string>()).find(filter) == string::npos) {
					continue;
				}
				if (total++ >= offset && int(items.size()) < limit) {
					items.push_back(fp);
				}
			}
			return { { "total", total }, { "items", items } };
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
			auto next = state;
			auto &entries = next["history"];
			auto cursor = next.at("cursor").get<size_t>();
			entries.erase(entries.begin() + cursor, entries.end());
			for (auto &c : diff.at("changes")) {
				write_change(next, c);
			}
			entries.push_back({ { "transaction", id }, { "changes", diff.at("changes") } });
			next["cursor"] = cursor + 1;
			next["revision"] = revision() + 1;
			next["applied"][id] = { { "plan", plan }, { "revision", revision() + 1 } };
			publish(std::move(next));
			return diff;
		}
		require(req.at("revision") == revision(), "stale revision", 4);
		if (command == "undo" || command == "redo") {
			auto target = req.at("transaction").get<string>();
			require(history().at(command) == target, "transaction is not the current history target", 4);
			auto next = state;
			int cursor = next.at("cursor");
			bool undo = command == "undo";
			const auto &changes = next.at("history").at(undo ? cursor - 1 : cursor).at("changes");
			for (auto &c : changes) {
				write_change(next, c, undo);
			}
			next["cursor"] = cursor + (undo ? -1 : 1);
			next["revision"] = revision() + 1;
			publish(std::move(next));
			return history();
		}
		if (command == "save") {
			auto expected = board->render(state.at("saved"), state.at("savedCopper"));
			require(load(path) == expected, "external file modification; save refused", 4);
			if (dirty()) {
				auto bytes = board->render(state.at("placements"), state.at("copper"));
				auto check = Board(bytes).data;
				auto current = inspect(Json::object());
				for (auto field : { "footprints", "segments", "vias", "nets", "layers", "outline", "preview3D" }) {
					require(check.at(field) == current.at(field), string("round trip failed: ") + field);
				}
				replace_file(path, bytes, &expected);
				auto next = state;
				next["saved"] = state.at("placements");
				next["savedCopper"] = state.at("copper");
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
		if (command == "drcInternal") {
			return respond(drc::check(Board(req.at("source").get<string>()), nm(req.at("clearance").get<string>(), true)), 0, "", nullptr);
		}
		if (command == "schema" || command == "doctor") {
			Json caps = { { "core", "0.0.1.0" }, { "routingGuides", true }, { "preview3D", "board geometry and simplified packages" }, { "drcEngines", { "internal", "kicad" } }, { "format", "20241229" }, { "units", "nm" }, { "coordinateEncoding", "decimal string" },
				{ "commands", { "inspect", "query", "history", "drc", "export", "plan", "diff", "apply", "undo", "redo", "save" } },
				{ "operations", { "move", "rotate", "flip", "lock", "unlock", "align", "distribute", "translate", "addTrack", "updateTrack", "deleteTrack", "addVia", "updateVia", "deleteVia" } }, { "rotation", "degrees CCW, 0.000001 precision" }, { "flipAxis", "vertical" }, { "routing", "two copper layers, straight segments and through vias" }, { "maxBatch", 1000 }, { "warnings", { "padBoundsOverlap" } }, { "fullDrc", false }, { "exports", true }, { "exportFormats", { "gerber", "drill", "step" } }, { "stepBoardOnly", true } };
			return respond(caps, 0, "", nullptr);
		}
		string key = req.at("session");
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
