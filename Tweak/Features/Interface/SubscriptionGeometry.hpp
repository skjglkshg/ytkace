#pragma once
#include <cmath>

// All x coordinates are relative to the current window, in points.
namespace subs_geometry {
// Only compensate a reserved chip row. In particular, a shrinking header
// must retain the negative offset applied by the native scroll animator.
inline double channelTop(double top, double viewport, double row, double chips) {
    if (!(viewport >= 0 && viewport <= row + 2 && row >= 58 && row <= 140 &&
          chips >= 24 && chips <= 72)) return top;
    const double gap = viewport - (top + row);
    return std::abs(gap - chips) <= 2 ? top + gap : top;
}

inline double withoutChips(double measured, double row, double chips) {
    if (!(chips > 0 && measured >= chips)) return measured;
    if (row > 0 && measured < row + chips - 2) return measured;
    return measured - chips;
}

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
