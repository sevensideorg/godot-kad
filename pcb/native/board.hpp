#pragma once

#include <nlohmann/json.hpp>

#include <algorithm>
#include <charconv>
#include <cstdint>
#include <limits>
#include <map>
#include <stdexcept>
#include <string>
#include <vector>

namespace pcb {
using Json = nlohmann::json;
using std::string;
using Nm = std::int64_t;

struct Error : std::runtime_error {
	int code;
	Error(int n, const string &msg) :
			std::runtime_error(msg), code(n) {}
};
inline void require(bool condition, const string &why, int code = 5) {
	if (!condition) {
		throw Error(code, why);
	}
}

// Decode signed decimals without a floating point round trip. Extra zeroes
// are harmless, but sub-nanometre precision is never silently truncated.
inline Nm nm(string s, bool explicit_unit = false) {
	int places = 6;
	if (s.ends_with("mm")) {
		s.resize(s.size() - 2);
	} else if (s.ends_with("nm")) {
		places = 0;
		s.resize(s.size() - 2);
	} else {
		require(!explicit_unit, "specify mm or nm", 2);
	}
	auto point = s.find('.');
	if (point != string::npos) {
		require(point > 0 && point + 1 < s.size(), "invalid decimal", 2);
		places -= int(s.size() - point - 1);
		s.erase(point, 1);
	}
	require(!s.empty() && s != "-", "missing coordinate", 2);
	while (places < 0 && s.ends_with('0')) {
		s.pop_back();
		++places;
	}
	require(places >= 0, "sub-nm precision", 2);
	s.append(places, '0');
	Nm n{};
	auto [end, err] = std::from_chars(s.data(), s.data() + s.size(), n);
	require(err == std::errc{} && end == s.data() + s.size(), "invalid or overflowing coordinate", 2);
	return n;
}
inline string mm(Nm n) {
	string digits = std::to_string(n);
	if (n < 0) {
		digits.erase(0, 1);
	}
	while (digits.size() < 7) {
		digits.insert(0, "0");
	}
	digits.insert(digits.size() - 6, ".");
	while (digits.ends_with('0')) {
		digits.pop_back();
	}
	if (digits.ends_with('.')) {
		digits.pop_back();
	}
	return (n < 0 ? "-" : "") + digits;
}

struct Token {
	string text;
	size_t start, end;
};
struct Expr {
	std::vector<Token> atoms;
	std::vector<Expr> children;
	const string &at(size_t i) const {
		require(i < atoms.size(), "missing value in KiCad expression");
		return atoms[i].text;
	}
	const Expr *find(const string &key) const {
		for (const auto &e : children) {
			if (e.at(0) == key) {
				return &e;
			}
		}
		return nullptr;
	}
	const Expr &get(const string &key) const {
		auto child = find(key);
		require(child, "missing " + key);
		return *child;
	}
	string value(const string &key, string fallback = "") const {
		auto child = find(key);
		return child && child->atoms.size() > 1 ? child->at(1) : fallback;
	}
};

class Parser {
	const string &s;
	size_t i = 0;
	void whitespace() {
		while (i < s.size()) {
			if (std::isspace(static_cast<unsigned char>(s[i]))) {
				++i;
			} else if (s[i] == ';') {
				while (i < s.size() && s[i] != '\n') {
					++i;
				}
			} else {
				break;
			}
		}
	}
	Expr read(unsigned depth) {
		require(depth < 128 && i < s.size() && s[i++] == '(', "invalid list or nesting");
		Expr e;
		for (;;) {
			whitespace();
			require(i < s.size(), "unterminated list");
			if (s[i] == ')') {
				++i;
				break;
			}
			if (s[i] == '(') {
				e.children.push_back(read(depth + 1));
				continue;
			}
			size_t start = i;
			string value;
			if (s[i] == '"') {
				++i;
				while (i < s.size() && s[i] != '"') {
					if (s[i] == '\\') {
						++i;
					}
					require(i < s.size(), "invalid escape");
					value += s[i++];
				}
				require(i < s.size(), "unterminated string");
				++i;
			} else {
				while (i < s.size() && !std::isspace(static_cast<unsigned char>(s[i])) &&
						s[i] != '(' && s[i] != ')') {
					value += s[i++];
				}
			}
			e.atoms.push_back({ std::move(value), start, i });
		}
		require(!e.atoms.empty(), "empty list");
		return e;
	}

public:
	explicit Parser(const string &bytes) :
			s(bytes) {}
	Expr parse() {
		whitespace();
		Expr e = read(0);
		whitespace();
		require(i == s.size() && e.at(0) == "kicad_pcb", "expected a single KiCad board");
		return e;
	}
};

inline Json xy(const Expr &e) {
	return Json::array({ std::to_string(nm(e.at(1))), std::to_string(nm(e.at(2))) });
}
struct Board {
	string source;
	Json data;
	std::map<string, std::pair<Token, Token>> spans;

	explicit Board(string bytes) :
			source(std::move(bytes)) {
		auto root = Parser(source).parse();
		require(root.value("version") == "20241229", "only KiCad 9 format 20241229 is supported");
		data = { { "units", "nm" }, { "format", "20241229" }, { "footprints", Json::array() },
			{ "segments", Json::array() }, { "vias", Json::array() }, { "outline", Json::array() },
			{ "layers", Json::array() }, { "nets", Json::array() }, { "zones", 0 } };
		for (const auto &l : root.get("layers").children) {
			data["layers"].push_back(l.at(1));
		}
		for (const auto &e : root.children) {
			auto kind = e.at(0);
			if (kind == "net") {
				data["nets"].push_back({ { "id", e.at(1) }, { "name", e.at(2) } });
			}
			if (kind == "zone") {
				data["zones"] = data["zones"].get<int>() + 1;
			}
			if (kind == "footprint") {
				const auto &pos = e.get("at");
				auto id = e.value("uuid");
				require(!id.empty() && !spans.contains(id), "missing or duplicate footprint UUID");
				auto center = xy(pos);
				spans.emplace(id, std::pair{ pos.atoms.at(1), pos.atoms.at(2) });
				Json fp = { { "id", id }, { "package", e.at(1) }, { "ref", "?" }, { "value", "" },
					{ "layer", e.value("layer") }, { "position", center },
					{ "angle", pos.atoms.size() > 3 ? pos.at(3) : "0" },
					{ "locked", e.find("locked") && e.value("locked") != "no" },
					{ "pads", Json::array() } };
				bool simple = e.value("layer") == "F.Cu";
				for (const auto &item : e.children) {
					if (item.at(0) == "property") {
						if (item.at(1) == "Reference") {
							fp["ref"] = item.at(2);
						}
						if (item.at(1) == "Value") {
							fp["value"] = item.at(2);
						}
					}
					if (item.at(0) == "zone" || item.at(0) == "group") {
						simple = false;
					}
					if (item.at(0) != "pad") {
						continue;
					}
					if (item.at(2) != "smd" || item.at(3) == "custom" || item.find("padstack")) {
						simple = false;
					}
					auto &loc = item.get("at");
					fp["pads"].push_back({ { "id", item.value("uuid") }, { "number", item.at(1) },
							{ "kind", item.at(2) }, { "shape", item.at(3) }, { "local", xy(loc) },
							{ "angle", loc.atoms.size() > 3 ? loc.at(3) : "0" },
							{ "size", xy(item.get("size")) }, { "net", item.value("net") } });
				}
				fp["movable"] = simple && !fp["locked"].get<bool>() && !root.find("group") && !root.find("zone");
				data["footprints"].push_back(std::move(fp));
			}
			if (kind == "segment" || ((kind == "gr_line" || kind == "gr_rect") && e.value("layer") == "Edge.Cuts")) {
				Json line = { { "id", e.value("uuid") }, { "kind", kind }, { "start", xy(e.get("start")) },
					{ "end", xy(e.get("end")) }, { "layer", e.value("layer") }, { "net", e.value("net") } };
				if (kind == "segment") {
					line["width"] = std::to_string(nm(e.value("width")));
				}
				data[kind == "segment" ? "segments" : "outline"].push_back(line);
			}
			if (kind == "via") {
				data["vias"].push_back({ { "id", e.value("uuid") }, { "net", e.value("net") },
						{ "position", xy(e.get("at")) }, { "size", std::to_string(nm(e.value("size"))) } });
			}
		}
	}

	string render(const Json &positions) const {
		std::map<size_t, std::pair<size_t, string>, std::greater<>> patches;
		for (const auto &[id, position] : positions.items()) {
			const auto &[x, y] = spans.at(id);
			int axis = 0;
			for (const auto *token : { &x, &y }) {
				Nm val = nm(position.at(axis++).get<string>() + "nm");
				if (nm(token->text) != val) {
					patches[token->start] = { token->end - token->start, mm(val) };
				}
			}
		}
		string result = source;
		for (auto &[pos, patch] : patches) {
			result.replace(pos, patch.first, patch.second);
		}
		return result;
	}
};
} // namespace pcb
