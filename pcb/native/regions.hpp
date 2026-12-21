#pragma once
#include "geometry.hpp"

namespace pcb::regions {
using Loop = std::vector<geometry::Point>;
using Loops = std::vector<Loop>;
using Islands = std::vector<Loops>;
// Union filled primitives and rounded strokes, then subtract drill contours.
// Coordinates stay in integer nanometres; output paths keep holes separate.
Islands profile(const Json &source);
Loops inset(const Loops &loops, double distance);
} // namespace pcb::regions
