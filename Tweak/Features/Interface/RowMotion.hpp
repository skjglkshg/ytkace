#pragma once
#include <cmath>
namespace row_motion {
// A Home pagination batch can also remove 8pt of padding from the row
// immediately above this thumbnail. Require the full observed shrink.
inline bool combinedHomeShift(double dh, double dy, double gap) {
    return gap >= 48 && gap <= 800 && std::abs(dh - gap) <= 2 &&
           std::abs(dy - gap * .5 - 8) <= 1;
}
// The centre moves by half the lost height. Rows below move by a whole
// gap per resized row. Do not catch ordinary sheet or scrolling motion.
inline bool matches(double delta, double gap, bool position, bool shrinking) {
    if (!(gap >= 8 && gap <= 800 && delta > 0)) return false;
    if (!position) return std::abs(delta-gap) <= 2;
    for (int rows=0; rows<=4; ++rows) {
        double factor = rows + (shrinking ? .5 : 0);
        if (factor > 0 && std::abs(delta-factor*gap) <= 2) return true;
    }
    return false;
}
}
