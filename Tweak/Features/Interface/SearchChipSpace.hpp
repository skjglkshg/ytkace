#pragma once
#include <cmath>

namespace search_chips {
// A hidden chip row can leave two reservations even though the list
// frame already excludes the toolbar. Do not infer this from a drag,
// a leading section spacer or the full-screen safe area. With no measured
// chip bounds, accept only the observed 44 + 48 pair (either order).
inline bool stacked(double barEnd, double listTop, double firstY, double inset,
                    double chipHeight, double toolbar) {
    if (!(barEnd > 0 && std::abs(listTop - barEnd) <= 1 && std::abs(firstY) <= 1 &&
          toolbar >= 40 && toolbar <= 52 && inset > 66 && inset < barEnd - 2)) return false;
    double rest = inset - toolbar;
    if (chipHeight >= 40 && chipHeight <= 52) return std::abs(rest - chipHeight) <= 1;
    return (chipHeight == 0 || chipHeight == 60) &&
           ((std::abs(toolbar-44) <= 1 && std::abs(rest-48) <= 1) ||
            (std::abs(toolbar-48) <= 1 && std::abs(rest-44) <= 1));
}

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

// Only reconcile a small *positive* remainder after an observed refresh.
// A leading section gap, a partially scrolled row and an ongoing pull are not insets.
inline double refreshRemainder(double bar, double list, double first, double natural,
                               double offset, double adjusted, bool anchored) {
    double gap = list + first + natural - bar;
    return anchored && bar > 0 && std::abs(list-bar) <= 1 && std::abs(first) <= 1 &&
           offset + adjusted <= 1.5 && offset + adjusted >= -8 &&
           gap >= .5 && gap <= 8 ? gap : 0;
}

inline bool pinned(double offset, double adjustedTop, bool interacting) {
    return !interacting && std::abs(offset + adjustedTop) <= 1.5;
}

// An attached list can still carry the previous full-screen offset while
// its frame has already moved below the search bar. Never treat that
// offset as the height of a chip. Only reconcile a confirmed top row.
inline bool attaching(double barEnd, double listTop, double firstY, double adjusted,
                      double offset, double gap) {
    return gap > 0 && std::abs(listTop - barEnd) <= 2 && std::abs(firstY) <= 2 &&
           offset < -adjusted && -offset <= barEnd + 2;
}

// Signed amount to subtract from the unmodified inset. A native refresh
// may leave the list with a *negative* scroll limit even though the list
// frame already starts directly below the bar. Correct only that overlap,
// not a scrolled cell, a partial header or an earlier app-owned adjustment.
inline double correction(double barEnd, double listTop, double firstY,
                         double natural, double chipHeight, double previous = 0,
                         double toolbar = 44) {
    if (stacked(barEnd, listTop, firstY, natural, chipHeight, toolbar))
        return listTop + firstY + natural - barEnd;
    double current = natural - previous;
    if (barEnd > 0 && std::isfinite(barEnd) && std::abs(listTop - barEnd) <= 2 &&
        std::abs(firstY) <= 2 && ((natural < -2 && -natural <= barEnd + 2) ||
        (current < -2 && -current <= barEnd + 2 && natural <= 66)))
        return listTop + firstY + natural - barEnd;
    return reserved(barEnd, listTop, firstY, natural, chipHeight);
}
}
