#pragma once
#include <cmath>

namespace ytkace {
struct LiveProgress {
    enum Change { none, stalled, resumed, interrupted };
    double previous = -1, lastMove = -1, lastTick = -1, duration = 0;
    bool advancing = false, waiting = false, explicitBuffer = false;

    // Monotonic timestamps. A suspended app or a scrub is not a network stall.
    Change sample(double now, double position, bool paused, bool buffering, bool seek) {
        bool valid = std::isfinite(position) && position >= 0;
        bool gap = lastTick >= 0 && now - lastTick > 3.0;
        lastTick = now;
        if (paused || seek || gap || (valid && previous >= 0 &&
            (position < previous - 0.25 || position > previous + 5.0))) {
            bool stopped = waiting;
            previous = valid ? position : -1;
            lastMove = now;
            advancing = waiting = explicitBuffer = false;
            return stopped ? interrupted : none;
        }
        if (waiting && explicitBuffer && !buffering && (!valid || previous < 0)) {
            duration = now - lastMove;
            lastMove = now;
            previous = valid ? position : -1;
            waiting = explicitBuffer = false;
            return resumed;
        }
        if (valid && previous >= 0 && position > previous + 0.03) {
            previous = position;
            duration = now - lastMove;
            lastMove = now;
            advancing = true;
            if (waiting) {
                waiting = false;
                return resumed;
            }
        } else if (valid && previous < 0) {
            previous = position;
            lastMove = now;
        }
        if (lastMove < 0) lastMove = now;
        if (!waiting && (buffering || (valid && advancing && now - lastMove >= 1.8))) {
            explicitBuffer = buffering;
            waiting = true;
            return stalled;
        }
        return none;
    }
};
}
