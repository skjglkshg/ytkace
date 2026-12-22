#pragma once

namespace shorts_backdrop {
// Coordinates are relative to the window. Prefer the pager's lower edge,
// since a floating bar may be narrower and inset from the sides and bottom.
inline double height(double width, double screen, double barTop,
                     double videoWidth, double videoBottom) {
    if (!(width > 0 && screen > 0)) return 0;
    double edge = barTop;
    if (videoWidth >= width * 0.85 && videoBottom > screen * 0.60 && videoBottom < screen)
        edge = videoBottom;
    double strip = screen - edge;
    return strip > 0 && strip < screen * 0.40 ? strip : 0;
}
}
