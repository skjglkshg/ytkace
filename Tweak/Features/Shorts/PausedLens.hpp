#pragma once
#include <string_view>

namespace paused_lens {
// Only extend ownership for a previously identified button. A missing
// renderer during fade-out must not cause the control to be revealed.
inline bool hold(bool enabled, bool attached, bool sameStack, double elapsed) {
    return enabled && attached && sameStack && elapsed >= 0 && elapsed < .48;
}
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

// Unlabelled 21.51.1 paused Lens. Require a centered Neon stack above
// the play control. A text label or a generic capsule alone is insufficient.
inline bool neon(double w, double h, double x, double y, double width, double height,
                 bool metal, bool renderer) {
    return metal && renderer && h > w && pill(w,h,x,y,width,height) &&
           width >= 78 && width <= 86 && height >= 30 && height <= 34 &&
           x >= w * .5 - 2 && x <= w * .5 + 2 &&
           y >= h * .36 && y <= h * .46;
}
}
