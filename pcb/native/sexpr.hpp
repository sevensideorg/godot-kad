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
		require(point > (s.starts_with('-') ? 1u : 0u) && point + 1 < s.size(), "invalid decimal", 2);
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
	size_t start = 0, end = 0;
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
		e.start = i - 1;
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
		e.end = i;
		require(!e.atoms.empty(), "empty list");
		return e;
	}

public:
	explicit Parser(const string &bytes) :
			s(bytes) {}
	Expr parse(const string &kind = "kicad_pcb") {
		whitespace();
		Expr e = read(0);
		whitespace();
		require(i == s.size() && e.at(0) == kind, "expected a single KiCad " + kind);
		return e;
	}
};

inline Json xy(const Expr &e) {
	Nm x = nm(e.at(1)), y = nm(e.at(2));
	constexpr Nm limit = 2147483647;
	require(x >= -limit && x <= limit && y >= -limit && y <= limit, "coordinate outside KiCad range");
	return Json::array({ std::to_string(x), std::to_string(y) });
}
} // namespace pcb
