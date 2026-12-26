#pragma once
#include <cmath>

namespace watch_pager {
// Portrait metadata carousel. Native pages leave 12pt on each side.
// The compact variant instead exposes ~32pt of the next card.
inline double target(double screen, double viewport, double width, double height) {
    if (!(screen >= 300 && screen <= 540 && viewport >= screen - 24.5 &&
          viewport <= screen + 1 && height >= 64 && height <= 124 &&
          width >= screen * .76 && width <= screen - 38)) return 0;
    return screen - 24;
}
inline bool strip(double viewport, double content, double width, int count) {
    return count >= 2 && count <= 5 && content > viewport &&
           content >= count * (width - 4) && content <= count * (width + 24) + 32;
}
inline int page(double x, double stride, int count) {
    if (!(stride > 0 && x > 0 && count > 1)) return 0;
    return x >= (count - 1) * stride ? count - 1 : int(x / stride + .5);
}
inline double origin(int index, double viewport, double width) {
    return index * viewport + (viewport - width) * .5;
}
}
