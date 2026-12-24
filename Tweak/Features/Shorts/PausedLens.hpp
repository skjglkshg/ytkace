#pragma once
#include <string_view>

namespace paused_lens {
inline bool label(std::string_view text) {
    return text == "レンズ" || text == "google レンズ" ||
           text == "googleレンズ" || text == "lens" || text == "google lens";
}
// Coordinates relative to the visible reel, never to the app window.
inline bool pill(double w, double h, double x, double y, double width, double height) {
    return w >= 240 && h >= 240 && width >= 42 && width <= 202 &&
           width <= w * .55 && height >= 18 && height <= 62 && width > height * 1.25 &&
           x >= w * .33 && x <= w * .67 && y >= h * .22 && y <= h * .62;
}
}
