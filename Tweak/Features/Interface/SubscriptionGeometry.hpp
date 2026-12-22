#pragma once
#include <cmath>

// All x coordinates are relative to the current window, in points.
namespace subs_geometry {
inline bool narrow(double window, double left, double width) {
    const double right = window - left - width;
    return window > 0 && width >= window * 0.55 && width <= window * 0.85 &&
           left >= 24 && right >= 24 && std::abs(left - right) <= 4;
}

inline bool full(double window, double left, double width) {
    return window > 0 && std::abs(left) <= 2 && std::abs(window - left - width) <= 2;
}

inline bool staleColumn(double window, double feedX, double feedWidth,
                        double headerX, double headerWidth) {
    return narrow(window, headerX, headerWidth) &&
           (full(window, feedX, feedWidth) ||
            (narrow(window, feedX, feedWidth) && std::abs(feedWidth - headerWidth) <= 4));
}

inline bool scrollLocked(bool previouslyEnabled, bool enabled, bool panEnabled,
                         double content, double viewport) {
    return previouslyEnabled && (!enabled || !panEnabled) && viewport > 0 && content > viewport + 2;
}

enum class Action { done, confirm, repair };

inline Action decideRecovery(unsigned pass, bool busy, bool narrowNow, bool lockedNow,
                    bool wasNarrow, bool wasLocked) {
    if (pass >= 3 || (!narrowNow && !lockedNow)) return Action::done;
    if (pass == 0 || busy) return pass < 2 ? Action::confirm : Action::done;
    return (narrowNow && wasNarrow) || (lockedNow && wasLocked) ? Action::repair : Action::done;
}
}
