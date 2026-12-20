#pragma once
#include "placement.hpp"

#include <bit>

namespace pcb::stackup {
inline bool supported(size_t n) {
	return n >= 2 && n <= 8 && n % 2 == 0;
}
inline string name(size_t i, size_t n) {
	return i == 0 ? "F.Cu" : i + 1 == n ? "B.Cu"
										: "In" + std::to_string(i) + ".Cu";
}

// Mask bits follow physical order, independent of KiCad's layer IDs.
inline int mask(const Json &layers, const string &layer) {
	if (layer == "*.Cu") {
		return (1 << layers.size()) - 1;
	}
	if (layer == "F&B.Cu") {
		return 1 | (1 << (layers.size() - 1));
	}
	auto it = std::find(layers.begin(), layers.end(), layer);
	return it == layers.end() ? 0 : 1 << (it - layers.begin());
}
inline int pad_mask(const Json &layers, const Json &pad) {
	int bits = 0;
	for (auto &l : pad.at("layers")) {
		bits |= mask(layers, l);
	}
	return bits;
}
inline Json make(const Json &op) {
	int n = op.at("count");
	require(op.at("count") == n && supported(n), "Choose 2, 4, 6 or 8 copper layers", 2);
	auto total = nm(op.at("thickness"), true);
	require(total > 0 && total <= 2147483647, "Invalid board thickness", 2);
	Json layers = Json::array(), foils = Json::array(), gaps = Json::array();
	auto dimension = [&](const string &key, int count, int i, Nm fallback) {
		Nm v = fallback;
		if (op.contains(key)) {
			auto &a = op.at(key);
			require(a.is_array() && int(a.size()) == count, "Wrong number of " + key, 2);
			v = nm(a.at(i), true);
		}
		require(v > 0 && v < total, "Stack thicknesses must be positive and fit the board", 2);
		return v;
	};
	Nm remaining = total;
	for (int i = 0; i < n; i++) {
		layers.push_back(name(i, n));
		auto v = dimension("foils", n, i, 35000);
		foils.push_back(v);
		remaining -= v;
	}
	for (int i = 0; i < n - 1; i++) {
		auto v = dimension("gaps", n - 1, i, remaining / (n - 1 - i));
		gaps.push_back(v);
		remaining -= v;
	}
	require(remaining == 0, "Foils and dielectric gaps must sum to board thickness", 2);
	return { { "layers", layers }, { "foils", foils }, { "gaps", gaps }, { "total", total } };
}

inline string insulation(size_t i, size_t n) {
	return n == 2 || i % 2 == 0 ? "core" : "prepreg";
}
inline string encode(const Json &stack) {
	string out = "(stackup";
	const auto &layers = stack.at("layers");
	for (size_t i = 0; i < layers.size(); ++i) {
		if (i) {
			out += "\n      (layer \"dielectric " + std::to_string(i) + "\" (type \"" + insulation(i, layers.size()) + "\") (thickness " + mm(stack.at("gaps")[i - 1]) + ") (material \"FR4\"))";
		}
		out += "\n      (layer \"" + layers[i].get<string>() + "\" (type \"copper\") (thickness " + mm(stack.at("foils")[i]) + "))";
	}
	return out + ")";
}

inline Json read(const Expr &root, const Json &layers, bool canonical) {
	Json result = { { "layers", layers }, { "editable", false } };
	const auto *setup = root.find("setup"), *general = root.find("general");
	if (!canonical || !general || !general->find("thickness") || !setup) {
		return result;
	}
	const auto *stack = setup->find("stackup");
	Json op = { { "count", layers.size() }, { "thickness", general->value("thickness") + "mm" } };
	bool simple = true;
	if (stack) {
		op["foils"] = op["gaps"] = Json::array();
		for (const auto &e : stack->children) {
			if ((e.at(0) == "copper_finish" && e.at(1) == "None") || (e.at(0) == "dielectric_constraints" && e.at(1) == "no")) {
				continue;
			}
			if (e.at(0) != "layer" || !e.find("thickness")) {
				simple = false;
				continue;
			}
			bool foil = e.value("type") == "copper";
			auto &a = op[foil ? "foils" : "gaps"];
			simple &= e.get("thickness").atoms.size() == 2 && e.atoms.size() == 2;
			if (foil) {
				simple &= a.size() == op.at("gaps").size() && a.size() < layers.size() && layers[a.size()] == e.at(1) && e.children.size() == 2;
			} else {
				// KiCad writes these two default FR4 properties on save.
				bool standard = e.value("epsilon_r") == "4.5" && e.value("loss_tangent") == "0.02";
				simple &= a.size() + 1 == op.at("foils").size() && e.value("material") == "FR4" && e.children.size() == (standard ? 5 : 3) && e.value("type") == insulation(a.size() + 1, layers.size());
			}
			a.push_back(e.value("thickness") + "mm");
		}
	}
	try {
		result = make(op);
		result["editable"] = simple;
		result["explicit"] = stack != nullptr;
	} catch (const Error &) {
		// Keep nonstandard stacks readable without flattening their layup.
	}
	return result;
}

// Reject dropping any layer still referenced by the live board, including
// graphics, zones and pad-specific layer lists outside editable geometry.
inline void check_removed(const Expr &e, const Json &next) {
	if (e.at(0) == "layer" || e.at(0) == "layers") {
		for (const auto &a : e.atoms) {
			if (a.text.starts_with("In") && a.text.ends_with(".Cu")) {
				require(mask(next, a.text) != 0, "Layer still in use: " + a.text);
			}
		}
	}
	for (const auto &child : e.children) {
		check_removed(child, next);
	}
}

inline void patch(Patches &edits, const Expr &root, const Json &stack) {
	auto &setup = root.get("setup");
	const auto &layers = stack.at("layers");
	edits.set(root.get("general").get("thickness").atoms.at(1), mm(stack.at("total")));
	size_t i = 1;
	for (auto &e : root.get("layers").children) {
		if (e.at(1).starts_with("In") && e.at(1).ends_with(".Cu")) {
			if (!mask(layers, e.at(1))) {
				edits.erase(e);
			} else {
				++i;
			}
		}
		if (e.at(1) == "B.Cu") {
			string extra;
			for (; i + 1 < layers.size(); ++i) {
				extra += "(" + std::to_string(2 * i + 2) + " \"" + name(i, layers.size()) + "\" signal) ";
			}
			if (!extra.empty()) {
				edits.insert(e.start, extra);
			}
		}
	}
	if (auto *old = setup.find("stackup")) {
		edits.edits[old->start] = { old->end - old->start, encode(stack) };
	} else {
		edits.insert(setup.end - 1, "\n    " + encode(stack));
	}
}
} // namespace pcb::stackup
