#pragma once
#include <cmath>

namespace search_chips {
// Use the space at the scroll limit. A pull to refresh, a status bar
// transition or an arbitrary offset delta does not measure a filter row.
inline double reserved(double barEnd, double listTop, double firstY,
                       double adjustedTop, double chipHeight) {
    if (!std::isfinite(barEnd) || !std::isfinite(listTop) || !std::isfinite(adjustedTop) ||
        !(barEnd > 0 && firstY >= -1 && firstY <= 72)) return 0;
    double gap = listTop + adjustedTop + firstY - barEnd;
    if (!(gap >= 30 && gap <= 66)) return 0;
    // Sometimes the chip controller arrives with zero bounds. Its
    // identity is still required by the caller even in that case.
    if (chipHeight >= 30 && chipHeight <= 66 && std::abs(gap - chipHeight) > 6) {
        // The combo's 60pt default can precede the actual 44–48pt row.
        if (!(chipHeight >= 58 && gap >= 42 && gap <= 50)) return 0;
    }
    return gap;
}

inline bool pinned(double offset, double adjustedTop, bool interacting) {
    return !interacting && std::abs(offset + adjustedTop) <= 1.5;
}
}
