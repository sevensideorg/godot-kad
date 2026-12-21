#pragma once
#include "mechanical.hpp"

#include <cmath>
#include <functional>
#include <numbers>
#include <set>

namespace pcb::groups {
// Only groups whose complete membership consists of footprint instances can be
// transformed here. Mixed/unknown groups remain preserved and explicitly gated.
struct Store {
	Json data = Json::object();
	std::map<string, std::set<string>> owners;
	void read(const Expr &root) {
		std::set<string> parts;
		for (auto &e : root.children) {
			if (e.at(0) == "footprint" && !mechanical::hole_name(e.at(1))) {
				parts.insert(e.value("uuid"));
			}
		}
		for (auto &e : root.children) {
			if (e.at(0) == "group") {
				string id = e.value("uuid", e.value("id", "group@" + std::to_string(e.start)));
				require(!data.contains(id), "Duplicate group identity");
				Json members = Json::array();
				if (auto m = e.find("members")) {
					for (size_t i = 1; i < m->atoms.size(); ++i) {
						members.push_back(m->at(i));
					}
				}
				bool locked = (e.find("locked") && e.value("locked") != "no") || std::any_of(e.atoms.begin(), e.atoms.end(), [](auto &v) { return v.text == "locked"; });
				data[id] = { { "name", e.atoms.size() > 1 ? e.at(1) : "" }, { "rawMembers", members }, { "members", Json::array() }, { "locked", locked }, { "supported", false }, { "reason", "" } };
			}
		}
		std::set<string> active, done;
		std::function<void(const string &)> resolve = [&](const string &id) {
			if (done.contains(id)) {
				return;
			}
			auto &g = data[id];
			if (active.contains(id)) {
				g["reason"] = "Cyclic group membership";
				return;
			}
			active.insert(id);
			std::set<string> members;
			bool valid = !g.at("locked").get<bool>() && !g.at("rawMembers").empty();
			string reason = g.at("locked") == true ? "Locked group" : "Unknown or mixed group member";
			for (string member : g.at("rawMembers")) {
				if (parts.contains(member)) {
					members.insert(member);
				} else if (data.contains(member)) {
					if (active.contains(member)) {
						valid = false;
						reason = "Cyclic group membership";
						continue;
					}
					resolve(member);
					valid &= data.at(member).at("supported").get<bool>();
					for (string child : data.at(member).at("members")) {
						members.insert(child);
					}
				} else {
					valid = false;
				}
			}
			g["members"] = members;
			g["supported"] = valid;
			g["reason"] = valid ? "" : reason;
			for (auto &member : members) {
				owners[member].insert(id);
			}
			active.erase(id);
			done.insert(id);
		};
		for (auto &[id, g] : data.items()) {
			resolve(id);
		}
	}
	bool blocked(const string &id) const {
		auto it = owners.find(id);
		if (it == owners.end()) {
			return false;
		}
		return std::any_of(it->second.begin(), it->second.end(), [&](auto &g) { return data.at(g).at("supported") == false; });
	}
	void check(const Json &changes, const Json &affected, const Json &poses) const {
		std::map<string, const Json *> edits;
		for (auto &c : changes) {
			if (c.contains("afterPose") && c.at("op") != "setValue" && c.at("op") != "setModel" && c.at("op") != "moveReference") {
				edits[c.at("id")] = &c;
			}
		}
		for (auto &[id, g] : data.items()) {
			bool touched = false;
			for (string member : g.at("members")) {
				touched |= edits.contains(member);
			}
			if (!touched) {
				continue;
			}
			require(g.at("supported") == true, "Group " + id + ": " + g.at("reason").get<string>());
			for (string member : g.at("members")) {
				require(affected.contains(member), "Transform the complete group " + id);
			}
			string first;
			for (string member : g.at("members")) {
				if (edits.contains(member)) {
					first = member;
					break;
				}
			}
			auto &a = poses.at(first);
			auto &b = edits.at(first)->at("afterPose");
			bool mirror = a.at("layer") != b.at("layer");
			Angle delta = norm(angle(b.at("angle")) - (mirror ? turn / 2 - angle(a.at("angle")) : angle(a.at("angle"))));
			for (string member : g.at("members")) {
				auto &old = poses.at(member);
				auto &after = edits.contains(member) ? edits.at(member)->at("afterPose") : old;
				Nm x = nm(old.at("position")[0].get<string>() + "nm") - nm(a.at("position")[0].get<string>() + "nm");
				Nm y = nm(old.at("position")[1].get<string>() + "nm") - nm(a.at("position")[1].get<string>() + "nm");
				if (mirror) {
					x = -x;
				}
				double t = double(delta) * 2 * std::numbers::pi / turn;
				Nm xx = std::llround(x * std::cos(t) + y * std::sin(t)) + nm(b.at("position")[0].get<string>() + "nm");
				Nm yy = std::llround(y * std::cos(t) - x * std::sin(t)) + nm(b.at("position")[1].get<string>() + "nm");
				if (edits.at(first)->at("op") == "lock" || edits.at(first)->at("op") == "unlock") {
					require(after.at("locked") == b.at("locked"), "Lock the complete group " + id);
				}
				require(nm(after.at("position")[0].get<string>() + "nm") == xx && nm(after.at("position")[1].get<string>() + "nm") == yy && angle(after.at("angle")) == norm(delta + (mirror ? turn / 2 - angle(old.at("angle")) : angle(old.at("angle")))) && after.at("layer") == (mirror ? flip_layer(old.at("layer")) : old.at("layer").get<string>()), "Group " + id + " requires one rigid transform");
			}
		}
	}
};
} // namespace pcb::groups
